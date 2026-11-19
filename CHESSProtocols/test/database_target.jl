# The database target (package extension): a compile reconstructs state at a ledger position, applies steps in
# memory and uploads the instructions as one protocol of encumbrances in one transaction.

using CHESSDatabase, Dates

function with_scratch_database(f)
    path = tempname() * ".db"
    create_db(path)
    connect_SQLite(path)
    try
        return f()
    finally
        rm(path; force = true)
    end
end

db_count(table) = only(query_db("SELECT COUNT(*) AS n FROM $table").n)
planned_volume(loc, id) = volume_estimate(stock(reconstruct_location(location_id(loc[id...]), get_last_sequence_id(), Dates.now(); encumbrances = true)))
recorded_volume(loc, id) = volume_estimate(stock(reconstruct_location(location_id(loc[id...]))))

@testset "database target" begin
    with_scratch_database() do
        exp_id = upload_experiment("compiler", "test")
        src = generate_location(ProtocolTestLab.PPlate96, "db source")
        dst = generate_location(ProtocolTestLab.PPlate96, "db target")
        bench = generate_location(ProtocolTestLab.PBench, "db bench")
        reader = generate_location(ProtocolTestLab.PReader, "db reader")
        upload(observe!, src[1, 1], rgt"water", 1000u"µL")
        ids = Dict("src" => src, "dst" => dst)

        @testset "target interface" begin
            t = DatabaseTarget(exp_id; roles = ids)
            @test completion_source(t) === :ledger
            @test resolve_role(t, "src", ["A1"]) isa Well
            @test volume_estimate(stock(resolve_role(t, "src", ["A1"]))) ≈ 1000u"µL"
            @test resolve_role(t, "dst") !== dst # a reconstruction, not the caller's object
            @test_throws RoleError resolve_role(t, "elsewhere")
            @test_throws RoleError resolve_role(t, "src", ["Z9"])
            @test start_state(t) === start_state(t.state)
            s = target_stamp(t)
            @test s["target"] == "database" && s["experiment_id"] == exp_id && s["enforce"] === true
            @test s["sequence_id"] == get_last_sequence_id() && s["binding"] == Dict("src" => location_id(src), "dst" => location_id(dst))
            # roles accept IDs as well as locations; a position and a time can be given
            t2 = DatabaseTarget(exp_id; roles = Dict("src" => location_id(src)), sequence_id = 1, time = DateTime(2100, 1, 1))
            @test t2.sequence_id == 1 && t2.time == DateTime(2100, 1, 1)
            @test volume_estimate(stock(resolve_role(t2, "src", ["A1"]))) == 0u"µL" # before the deposit
            @test_throws ArgumentError DatabaseTarget(exp_id; roles = Dict("src" => "plate"))
            @test_throws ArgumentError DatabaseTarget(exp_id; roles = ids, time = DateTime(1900, 1, 1))
        end

        @testset "compile and commit" begin
            p = sample_protocol()
            t = DatabaseTarget(exp_id; roles = ids)
            c = compile(p, t)
            @test succeeded(c) && length(instructions(t)) == 3
            @test c.stamp.target["sequence_id"] == t.sequence_id && c.stamp.step_types == ["placeholder_split@1", "placeholder_transfer@1"]
            @test volume_estimate(stock(resolve_role(t, "dst", ["B2"]))) ≈ 50u"µL" # planned state, in memory
            @test recorded_volume(dst, (2, 2)) == 0u"µL" # nothing uploaded yet
            before = (db_count("Protocols"), db_count("Encumbrances"))

            rec = commit!(c)
            @test rec isa CommitRecord && rec.protocol_name == "demo r1" && rec.stamp === c.stamp
            @test length(rec.encumbrance_ids) == 3 && issorted(rec.encumbrance_ids)
            @test (db_count("Protocols"), db_count("Encumbrances")) == (before[1] + 1, before[2] + 3)
            @test only(query_db("SELECT Name FROM Protocols WHERE ID = ?", (rec.protocol_id,)).Name) == "demo r1"
            @test query_db("SELECT ProtocolID FROM Encumbrances WHERE ID IN ($(join(rec.encumbrance_ids, ",")))").ProtocolID == fill(rec.protocol_id, 3)
            @test rec.protocol_id in CHESSDatabase.get_all_protocols().ProtocolID
            st = CHESSDatabase.get_encumbrance_status(rec.protocol_id)
            @test st.Operation == fill("Transfer", 3) && st.IsComplete == fill(false, 3)
            @test CHESSDatabase.get_protocol_status([rec.protocol_id]).Total == [3]

            # the encumbrances replay to the planned state; the ledger and the caller's objects are unchanged
            @test planned_volume(dst, (2, 2)) ≈ 50u"µL" && planned_volume(dst, (2, 3)) ≈ 100u"µL"
            @test planned_volume(src, (1, 1)) ≈ 850u"µL"
            @test recorded_volume(dst, (2, 2)) == 0u"µL" && recorded_volume(src, (1, 1)) ≈ 1000u"µL"
            @test volume_estimate(stock(dst[2, 2])) == 0u"µL"

            # the trace maps each encumbrance back to its step
            @test [x.step_id for x in trace(t)] == ["s1", "s2", "s2"] && [x.path for x in trace(t)][3] == ["s2", "s2.2"]

            # a second commit of the same compile is refused by the database and leaves nothing behind
            @test_throws Exception commit!(c)
            @test (db_count("Protocols"), db_count("Encumbrances")) == (before[1] + 1, before[2] + 3)
        end

        @testset "a later stage compiles against the planned state of an earlier one" begin
            # stage 1 left 50 µL planned in dst/B2 and 100 µL in dst/B3
            t = DatabaseTarget(exp_id; roles = ids)
            @test volume_estimate(stock(resolve_role(t, "dst", ["B2"]))) ≈ 50u"µL"
            ok = Protocol("stage2", [opstep("pour", :transfer; source = "dst/B2", destination = "dst/D1", quantity = "40 µL")];
                          roles = ["dst"])
            c = compile(ok, t)
            @test succeeded(c)
            rec = commit!(c)
            @test rec.protocol_name == "stage2 r1"
            @test planned_volume(dst, (2, 2)) ≈ 10u"µL" && planned_volume(dst, (4, 1)) ≈ 40u"µL"

            # more than stage 1 leaves is an error
            bad = Protocol("stage3", [opstep("too_much", :transfer; source = "dst/B2", destination = "dst/D2", quantity = "80 µL")];
                           roles = ["dst"])
            cb = compile(bad, DatabaseTarget(exp_id; roles = ids))
            @test !succeeded(cb) && only(cb.diagnostics).step_id == "too_much"
            @test_throws ArgumentError commit!(cb)

            # a position before stage 1 does not see it
            t0 = DatabaseTarget(exp_id; roles = ids, sequence_id = t.sequence_id - 100 > 0 ? 1 : 1)
            @test volume_estimate(stock(resolve_role(t0, "dst", ["B2"]))) == 0u"µL"
            # a protocol that is not enforced is not part of the state
            unenforced = Protocol("unenforced", [opstep("p", :transfer; source = "src/A1", destination = "dst/E1", quantity = "10 µL")];
                                  roles = ["src", "dst"])
            ce = compile(unenforced, DatabaseTarget(exp_id; roles = ids, enforce = false))
            commit!(ce)
            @test planned_volume(dst, (5, 1)) == 0u"µL"
            @test volume_estimate(stock(resolve_role(DatabaseTarget(exp_id; roles = ids), "dst", ["E1"]))) == 0u"µL"
        end

        @testset "a failed upload rolls back the whole group" begin
            before = (db_count("Protocols"), db_count("Encumbrances"), db_count("Ledger"))
            t = DatabaseTarget(exp_id; roles = ids)
            # the compile's state holds more than the database does, so the second transfer compiles but cannot upload
            deposit!(resolve_role(t, "src", ["A2"]), 500u"µL" * rgt"water")
            p = Protocol("drift", [opstep("a", :transfer; source = "src/A1", destination = "dst/F1", quantity = "10 µL"),
                                   opstep("b", :transfer; source = "src/A2", destination = "dst/F2", quantity = "400 µL")];
                         roles = ["src", "dst"])
            c = compile(p, t)
            @test succeeded(c)
            @test_throws Exception commit!(c)
            @test (db_count("Protocols"), db_count("Encumbrances"), db_count("Ledger")) == before
            @test isempty(query_db("SELECT ID FROM Protocols WHERE Name = 'drift r1'"))
        end

        @testset "naming, enforcement and the other operation kinds" begin
            steps = [
                opstep("t", :transfer; source = "src/A1", destination = "dst/G1", quantity = "100 µL", class = "liquid", aseptic = false),
                opstep("d", :discard; source = "dst/G1", quantity = "20 µL", class = "liquid"),
                opstep("o", :observe; location = "dst/G2", component = "water", quantity = "30 µL"),
                opstep("s", :observe; location = "dst/G3", facet = "sterile", value = true),
                opstep("l", :lock; location = "dst"),
                opstep("u", :unlock; location = "dst"),
                opstep("m", :move; child = "dst", parent = "bench", lock = true),
                opstep("a", :activate; location = "dst"),
                opstep("x", :deactivate; location = "dst"),
                opstep("h", :set_attribute; location = "bench", attribute = 40),
                opstep("r", :plan_read; location = "dst/G1", read = "PAbsorbance", instrument = "reader"),
            ]
            p = Protocol("kinds", steps; roles = ["src", "dst", "bench", "reader"])
            t = DatabaseTarget(exp_id; roles = Dict("src" => src, "dst" => dst, "bench" => bench, "reader" => reader), name = "kinds, stage 4")
            c = compile(p, t)
            @test succeeded(c)
            rec = commit!(c)
            @test rec.protocol_name == "kinds, stage 4"
            ops = CHESSDatabase.get_encumbrance_status(rec.protocol_id).Operation
            @test ops == ["Transfer", "Discard", "Observation", "Observation", "Lock", "Lock", "Movement", "Activity", "Activity",
                          "Environment Attribute", "Read"]
            @test length(rec.encumbrance_ids) == length(instructions(t))
            tr = CHESSDatabase.get_encumbered_transfer(rec.encumbrance_ids[1])
            @test only(tr.Aseptic) == 0 && only(tr.ComponentClass) == "liquid" && only(tr.Quantity) == 100
            dc = CHESSDatabase.get_encumbered_discard(rec.encumbrance_ids[2])
            @test only(dc.ComponentClass) == "liquid" && only(dc.Aseptic) == 1 && only(dc.Quantity) == 20
            @test only(CHESSDatabase.get_encumbered_read(rec.encumbrance_ids[end]).ReadType) == "PAbsorbance"
            @test location_id(parent(reconstruct_location(location_id(dst); encumbrances = true))) == location_id(bench)
            @test parent(reconstruct_location(location_id(dst))) === nothing # not on the ledger
            g1 = reconstruct_location(location_id(dst[7, 1]); encumbrances = true)
            @test volume_estimate(stock(g1)) ≈ 80u"µL"
            @test !is_sterile(g1)
        end

        @testset "a time course of 80 points x 96 wells is one group of 7,680 instructions" begin
            plate = generate_location(ProtocolTestLab.PPlate96, "db time course plate")
            p = Protocol("kinetic", [Step("tc", "placeholder_time_course", 1, Dict("plate" => "plate", "count" => 80))]; roles = ["plate"])
            before = (db_count("Encumbrances"), db_count("EncumberedReads"), db_count("Ledger"))
            t_compile = @elapsed (c = compile(p, DatabaseTarget(exp_id; roles = Dict("plate" => plate))))
            @test succeeded(c) && length(instructions(c.target)) == 7680
            @test length(c.steps[1].children) == 80
            t_commit = @elapsed (rec = commit!(c))
            @info "7,680-instruction group" compile_seconds = round(t_compile; digits = 2) commit_seconds = round(t_commit; digits = 2)
            @test length(rec.encumbrance_ids) == 7680 && length(unique(rec.encumbrance_ids)) == 7680
            @test db_count("Encumbrances") == before[1] + 7680 && db_count("EncumberedReads") == before[2] + 7680
            @test db_count("Ledger") == before[3] + 1 # the protocol's enforcement; encumbrances have no ledger entry
            @test CHESSDatabase.get_protocol_status([rec.protocol_id]).Total == [7680]
            # 80 planned reads on every well; the k-th real read completes the k-th planned read of its well
            @test only(unique(query_db("SELECT COUNT(*) AS n FROM EncumberedReads WHERE EncumbranceID IN (SELECT ID FROM Encumbrances WHERE ProtocolID = ?) GROUP BY LocationID", (rec.protocol_id,)).n)) == 80
            # the trace in step order: point k of well j is instruction (k - 1) * 96 + j
            @test trace(c.target)[96 * 79 + 5].path == ["tc", "tc.80"]
            @test t_compile < 300 && t_commit < 300
        end
    end
end
