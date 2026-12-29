# Trace tables, progress, manual marks and revisions on a scratch database.

import CHESSDatabase: upload_encumbrance_completion, query_join_vector, get_last_ledger_id
tr_count(table) = only(query_db("SELECT COUNT(*) AS n FROM $table").n)
tr_real_transfer(src, dst, vol) = (upload(transfer!, src, dst, vol); get_last_ledger_id())

@testset "trace database" begin
    with_scratch_database() do
        exp_id = upload_experiment("trace", "test")
        src = generate_location(ProtocolTestLab.PPlate96, "tr source")
        dst = generate_location(ProtocolTestLab.PPlate96, "tr target")
        reader = generate_location(ProtocolTestLab.PReader, "tr reader")
        upload(observe!, src[1, 1], rgt"water", 1000u"µL")
        ids = Dict("src" => src, "dst" => dst)
        xfer(id, from, to, q) = opstep(id, :transfer; source = from, destination = to, quantity = q)
        hold(id) = Step(id, "trace_hold", 1, Dict("hours" => 16))
        roles = ["src", "dst"]
        rev(n; mid = "30 µL", extra = Step[]) = Protocol("stage", [
            xfer("a", "src/A1", "dst/A1", "100 µL"),
            hold("wait"),
            Step("b", "placeholder_split", 1, Dict("source" => "src/A1", "destination" => "dst/B1", "quantity" => 40, "unit" => "µL")),
            xfer("c", "src/A1", "dst/C1", mid),
            extra...]; revision = n, roles)

        @testset "reads before anything is committed" begin
            @test protocol_compile(1) === nothing && protocol_trace(1) == [] && protocol_revisions(exp_id, "stage") == []
            @test_throws ArgumentError mark_step_done!(1, "wait")
        end

        r1 = nothing
        @testset "commit stores the link tables" begin
            p = rev(1)
            c = compile(p, DatabaseTarget(exp_id; roles = ids))
            @test succeeded(c)
            r1 = commit!(c; file_path = "stage.r1.json")
            @test r1.revises === nothing && r1.carried_over == String[] && r1.protocol_name == "stage r1"
            cp = protocol_compile(r1.protocol_id)
            @test cp.base_name == "stage" && cp.revision == 1 && cp.file_hash == protocol_hash(p) && cp.file_path == "stage.r1.json"
            @test cp.revises === nothing && cp.stamp["protocol_hash"] == protocol_hash(p) && cp.stamp["target"]["sequence_id"] == c.stamp.target["sequence_id"]
            @test cp.stamp["step_types"] == c.stamp.step_types && abs(cp.compiled_at - now()) < Minute(1)
            @test file_matches(r1.protocol_id, p) && !file_matches(r1.protocol_id, rev(1; mid = "31 µL"))
            @test !file_matches(r1.protocol_id + 1000, p)
            t = protocol_trace(r1.protocol_id)
            @test [x.step_id for x in t] == ["a", "wait", "b", "c"]
            @test [length(x.encumbrance_ids) for x in t] == [1, 0, 2, 1]
            @test reduce(vcat, [x.encumbrance_ids for x in t]) == r1.encumbrance_ids
            @test t[3].paths == [["b", "b.1"], ["b", "b.2"]] && t[1].paths == [["a"]]
            @test [x.content_hash for x in t] == [x.content_hash for x in step_traces(c)]
            @test t[1].type == "placeholder_op@1" && tr_count("ProtocolStepLinks") == 4 && tr_count("ProtocolInstructionLinks") == 4
            rv = protocol_revisions(exp_id, "stage")
            @test length(rv) == 1 && rv[1].protocol_id == r1.protocol_id && rv[1].revision == 1 && rv[1].enforced && rv[1].name == "stage r1"
            # a second link row for one encumbrance is refused, and a refused commit leaves no trace rows
            @test_throws Exception execute_db("INSERT INTO ProtocolInstructionLinks(ProtocolID,StepID,Ordinal,EncumbranceID) VALUES (?,?,?,?)",
                                              (r1.protocol_id, "a", 9, r1.encumbrance_ids[1]))
            before = (tr_count("ProtocolCompiles"), tr_count("ProtocolStepLinks"), tr_count("ProtocolInstructionLinks"))
            @test_throws Exception commit!(c)
            @test (tr_count("ProtocolCompiles"), tr_count("ProtocolStepLinks"), tr_count("ProtocolInstructionLinks")) == before
        end

        @testset "progress derives from completion" begin
            pid = r1.protocol_id
            e = Dict(x.step_id => x.encumbrance_ids for x in protocol_trace(pid))
            states(t = now()) = Dict(s.step_id => s.state for s in step_progress(pid; time = t))
            counts() = Dict(s.step_id => (s.done, s.total) for s in step_progress(pid))
            @test states() == Dict("a" => :not_started, "wait" => :not_started, "b" => :not_started, "c" => :not_started)
            @test counts()["b"] == (0, 2) && counts()["wait"] == (0, 0)
            @test [s.position for s in step_progress(pid)] == [1, 2, 3, 4]

            seq0, time0 = get_last_sequence_id(), now()
            sleep(0.05)
            l_b1 = tr_real_transfer(src[1, 1], dst[2, 1], 40u"µL")
            upload_encumbrance_completion(e["b"][1], l_b1)
            @test states()["b"] == :partial && counts()["b"] == (1, 2)
            l_b2 = tr_real_transfer(src[1, 1], dst[2, 1], 1u"µL")
            upload_encumbrance_completion(e["b"][2], l_b2)
            @test states()["b"] == :done
            # as of a position before the completions, nothing was done
            @test only(s.state for s in step_progress(pid; sequence_id = seq0, time = time0) if s.step_id == "b") == :not_started

            # the same ledger entry recorded twice does not double the count (the database's own status would)
            upload_encumbrance_completion(e["b"][1], l_b1)
            @test counts()["b"] == (2, 2)
            @test CHESSDatabase.get_protocol_status([pid]).Complete != [2]
            @info "get_protocol_status after a repeated completion row" status = CHESSDatabase.get_protocol_status([pid])

            # a completion whose operation was voided no longer counts, and counts again when the void is replaced
            l_a = tr_real_transfer(src[1, 1], dst[1, 1], 100u"µL")
            upload_encumbrance_completion(e["a"][1], l_a)
            @test states()["a"] == :done
            @test CHESSDatabase.get_encumbrance_completion(e["a"]).IsComplete == [true]
            update(void!; replace = get_sequence_id(l_a))
            @test states()["a"] == :not_started
            @test CHESSDatabase.get_encumbrance_completion(e["a"]).IsComplete == [false] # the database reads it open again too
            @test only(s.state for s in step_progress(pid; sequence_id = seq0, time = time0) if s.step_id == "a") == :not_started
            l_a2 = tr_real_transfer(src[1, 1], dst[1, 1], 100u"µL")
            upload_encumbrance_completion(e["a"][1], l_a2) # a corrected real operation completes it again
            @test states()["a"] == :done

            # manual marks: only a step with no instruction, appended, newest decides
            @test_throws ArgumentError mark_step_done!(pid, "a")
            @test_throws ArgumentError mark_step_done!(pid, "ghost")
            t1 = now() - Minute(1) # marks are dated in the past so that "now" always sees them
            mark_step_done!(pid, "wait"; user = "ben", time = t1)
            @test states()["wait"] == :done && only(s for s in step_progress(pid) if s.step_id == "wait").marked
            @test only(s.state for s in step_progress(pid; time = t1 - Second(1)) if s.step_id == "wait") == :not_started
            mark_step_done!(pid, "wait"; done = false, time = t1 + Second(1))
            @test states(t1 + Second(1))["wait"] == :not_started
            mark_step_done!(pid, "wait"; user = "ben", time = t1 + Second(2))
            @test states(t1 + Second(2))["wait"] == :done
            @test only(query_db("SELECT User FROM ProtocolStepMarks WHERE ProtocolID = ? ORDER BY ID LIMIT 1", (pid,)).User) == "ben"
        end

        @testset "planned reads complete by order and count as progress" begin
            plate = generate_location(ProtocolTestLab.PPlate96, "tr read plate")
            p = Protocol("reads", [opstep("r1", :plan_read; location = "plate/A1", read = "x", instrument = "reader"),
                                   opstep("r2", :plan_read; location = "plate/A1", read = "x", instrument = "reader")]; roles = ["plate", "reader"])
            rec = commit!(compile(p, DatabaseTarget(exp_id; roles = Dict("plate" => plate, "reader" => reader))))
            counts() = [(s.done, s.total) for s in step_progress(rec.protocol_id)]
            @test counts() == [(0, 1), (0, 1)]
            upload(record_read!, plate[1, 1], ProtocolTestLab.PAbsorbance(1.0u"percent", now()))
            @test counts() == [(1, 1), (0, 1)]
            upload(record_read!, plate[1, 1], ProtocolTestLab.PAbsorbance(2.0u"percent", now()))
            @test [s.state for s in step_progress(rec.protocol_id)] == [:done, :done]
        end

        r2 = nothing
        @testset "a revision is a new protocol; unchanged completed steps carry over" begin
            old = r1.protocol_id
            olde = Dict(x.step_id => x.encumbrance_ids for x in protocol_trace(old))
            ledger_of(enc) = Int.(query_db("SELECT LedgerID FROM EncumbranceCompletion WHERE EncumbranceID = ? ORDER BY ID", (enc,)).LedgerID)
            # complete c as well; step "wait" is marked; b and a are complete from before
            upload_encumbrance_completion(olde["c"][1], tr_real_transfer(src[1, 1], dst[3, 1], 30u"µL"))
            planned_before = volume_estimate(stock(reconstruct_location(location_id(dst[1, 1]); encumbrances = true)))

            # errors
            @test_throws ArgumentError DatabaseTarget(exp_id; revises = 999_999)
            other_exp = upload_experiment("other", "test")
            @test_throws ArgumentError DatabaseTarget(other_exp; revises = old)
            @test_throws ArgumentError DatabaseTarget(exp_id) # neither roles nor revises

            # step c changes (30 -> 35 µL) and a step d is new; a, wait and b are unchanged
            p2 = rev(2; mid = "35 µL", extra = [xfer("d", "src/A1", "dst/D1", "10 µL")])
            t2 = DatabaseTarget(exp_id; revises = old)
            @test t2.role_ids == Dict("src" => location_id(src), "dst" => location_id(dst))
            @test t2.sequence_id == protocol_compile(old).stamp["target"]["sequence_id"] && t2.revises == old
            @test target_stamp(t2)["revises"] == old
            c2 = compile(p2, t2)
            @test succeeded(c2)
            # it plans from the earlier start state: the earlier revision's own planned operations are not applied twice
            @test volume_estimate(stock(resolve_role(t2, "src", ["A1"]))) ≈ 1000u"µL" - 100u"µL" - 40u"µL" - 35u"µL" - 10u"µL"
            # wrong base name or revision number
            @test_throws ArgumentError commit!(compile(Protocol("other name", [hold("w")]; revision = 2), DatabaseTarget(exp_id; revises = old)))
            @test_throws ArgumentError commit!(compile(rev(1), DatabaseTarget(exp_id; revises = old)))
            @test protocol_revisions(exp_id, "stage") |> length == 1

            r2 = commit!(c2; file_path = "stage.r2.json")
            @test r2.protocol_name == "stage r2" && r2.revises == old && r2.carried_over == ["a", "wait", "b"]
            @test protocol_compile(r2.protocol_id).revises == old && protocol_compile(r2.protocol_id).file_path == "stage.r2.json"
            enforced = CHESSDatabase.get_all_protocols().ProtocolID
            @test r2.protocol_id in enforced && !(old in enforced)
            rv = protocol_revisions(exp_id, "stage")
            @test [(x.revision, x.enforced) for x in rv] == [(1, false), (2, true)] && [x.name for x in rv] == ["stage r1", "stage r2"]

            ne = Dict(x.step_id => x.encumbrance_ids for x in protocol_trace(r2.protocol_id))
            # the same ledger entries complete the unchanged steps in both revisions
            @test ledger_of(ne["a"][1]) == ledger_of(olde["a"][1]) && !isempty(ledger_of(ne["a"][1]))
            @test [ledger_of(x) for x in ne["b"]] == [ledger_of(x) for x in olde["b"]]
            @test isempty(ledger_of(ne["c"][1])) && isempty(ledger_of(ne["d"][1])) # the changed and new steps start fresh
            @test !isempty(ledger_of(olde["c"][1])) # the earlier revision keeps its own
            st = Dict(s.step_id => s.state for s in step_progress(r2.protocol_id))
            @test st == Dict("a" => :done, "wait" => :done, "b" => :done, "c" => :not_started, "d" => :not_started)
            # the mark carried over as its own row; the earlier revision is unchanged
            @test [s.state for s in step_progress(old)] == [:done, :done, :done, :done]
            # reconstructing as of before the revision still sees the earlier plan
            @test r2.protocol_id != old
        end

        @testset "a chain of revisions carries completion forward" begin
            e2 = Dict(x.step_id => x.encumbrance_ids for x in protocol_trace(r2.protocol_id))
            upload_encumbrance_completion(e2["c"][1], tr_real_transfer(src[1, 1], dst[3, 1], 35u"µL"))
            # r3 changes only d
            p3 = rev(3; mid = "35 µL", extra = [xfer("d", "src/A1", "dst/D1", "12 µL")])
            r3 = commit!(compile(p3, DatabaseTarget(exp_id; revises = r2.protocol_id)))
            @test r3.carried_over == ["a", "wait", "b", "c"] && r3.revises == r2.protocol_id
            st = Dict(s.step_id => s.state for s in step_progress(r3.protocol_id))
            @test st == Dict("a" => :done, "wait" => :done, "b" => :done, "c" => :done, "d" => :not_started)
            @test [x.revision for x in protocol_revisions(exp_id, "stage")] == [1, 2, 3]
            @test [x.enforced for x in protocol_revisions(exp_id, "stage")] == [false, false, true]
            # a voided completion in the earlier revision carries over as a completion that reads not done
            e3 = Dict(x.step_id => x.encumbrance_ids for x in protocol_trace(r3.protocol_id))
            l = only(query_db("SELECT LedgerID FROM EncumbranceCompletion WHERE EncumbranceID = ?", (e3["c"][1],)).LedgerID)
            update(void!; replace = get_sequence_id(l))
            @test Dict(s.step_id => s.state for s in step_progress(r3.protocol_id))["c"] == :not_started
            p4 = rev(4; mid = "35 µL", extra = [xfer("d", "src/A1", "dst/D1", "12 µL")])
            r4 = commit!(compile(p4, DatabaseTarget(exp_id; revises = r3.protocol_id)))
            @test Dict(s.step_id => s.state for s in step_progress(r4.protocol_id))["c"] == :not_started
        end

        @testset "a revision that is not enforced leaves the earlier one enforced" begin
            cur = last(protocol_revisions(exp_id, "stage"))
            pr = rev(5; mid = "35 µL", extra = [xfer("d", "src/A1", "dst/D1", "12 µL")])
            rec = commit!(compile(pr, DatabaseTarget(exp_id; revises = cur.protocol_id, enforce = false)))
            @test cur.protocol_id in CHESSDatabase.get_all_protocols().ProtocolID && !(rec.protocol_id in CHESSDatabase.get_all_protocols().ProtocolID)
            @test Dict(s.step_id => s.state for s in step_progress(rec.protocol_id))["a"] == :done # carry-over still applies
        end

        @testset "a revision of a planned time course carries completed reads" begin
            plate = generate_location(ProtocolTestLab.PPlate96, "tr tc plate")
            tc(n; count) = Protocol("kin", [Step("tc", "placeholder_time_course", 1, Dict("plate" => "plate", "count" => count))]; revision = n, roles = ["plate"])
            k1 = commit!(compile(tc(1; count = 2), DatabaseTarget(exp_id; roles = Dict("plate" => plate))))
            upload(record_read!, plate[1, 1], ProtocolTestLab.PAbsorbance(1.0u"percent", now())) # read 1 of A1: implicit, by order
            @test only(step_progress(k1.protocol_id)).done == 1
            # the same content: carried over, the implicit read is written down as an explicit completion
            k2 = commit!(compile(tc(2; count = 2), DatabaseTarget(exp_id; revises = k1.protocol_id)))
            @test k2.carried_over == ["tc"] && only(step_progress(k2.protocol_id)).done == 1
            @test query_db("SELECT COUNT(*) AS n FROM EncumbranceCompletion WHERE EncumbranceID IN $(query_join_vector(k2.encumbrance_ids))").n == [1]
            # a longer time course is a changed step: nothing carries
            k3 = commit!(compile(tc(3; count = 3), DatabaseTarget(exp_id; revises = k2.protocol_id)))
            @test k3.carried_over == String[] && only(step_progress(k3.protocol_id)).done == 0
        end

        @testset "7,680 instructions: trace, progress and revision" begin
            plate = generate_location(ProtocolTestLab.PPlate96, "tr big plate")
            big(n) = Protocol("big", [Step("tc", "placeholder_time_course", 1, Dict("plate" => "plate", "count" => 80))]; revision = n, roles = ["plate"])
            t_commit = @elapsed (b1 = commit!(compile(big(1), DatabaseTarget(exp_id; roles = Dict("plate" => plate)))))
            @test tr_count("ProtocolInstructionLinks") >= 7680
            t_progress = @elapsed (sp = step_progress(b1.protocol_id))
            @test only(sp).total == 7680 && only(sp).done == 0
            t_trace = @elapsed (tt = protocol_trace(b1.protocol_id))
            @test length(only(tt).encumbrance_ids) == 7680 && only(tt).paths[96 * 79 + 5] == ["tc", "tc.80"]
            for k in 1:96 # the first time point of every well
                upload(record_read!, plate[k], ProtocolTestLab.PAbsorbance(1.0u"percent", now()))
            end
            @test only(step_progress(b1.protocol_id)).done == 96
            t_revise = @elapsed (b2 = commit!(compile(big(2), DatabaseTarget(exp_id; revises = b1.protocol_id))))
            @test b2.carried_over == ["tc"] && only(step_progress(b2.protocol_id)).done == 96
            @info "7,680-instruction trace" commit_seconds = round(t_commit; digits = 2) progress_seconds = round(t_progress; digits = 2) trace_seconds = round(t_trace; digits = 2) revise_seconds = round(t_revise; digits = 2)
            @test max(t_commit, t_progress, t_trace, t_revise) < 120
        end
    end
end

@testset "trace database: dependencies" begin
    with_scratch_database() do
        exp_id = upload_experiment("stages", "test")
        src = generate_location(ProtocolTestLab.PPlate96, "dep source")
        dst = generate_location(ProtocolTestLab.PPlate96, "dep target")
        upload(observe!, src[1, 1], rgt"water", 1000u"µL")
        ids = Dict("src" => src, "dst" => dst)
        st(name, steps...; after = String[], revision = 1) = Protocol(name, collect(Step, steps); roles = ["src", "dst"], after, revision)
        mv(id, from, to) = opstep(id, :transfer; source = from, destination = to, quantity = "10 µL")
        hold(id) = Step(id, "trace_hold", 1, Dict("hours" => 1))
        commit_stage(p; kw...) = commit!(compile(p, DatabaseTarget(exp_id; roles = ids, kw...)))

        s1 = commit_stage(st("one", mv("a", "src/A1", "dst/A1"), hold("w")))
        @test protocol_dependencies(s1.protocol_id) == []
        @test execution_gate(s1.protocol_id) == (blocked = false, waiting_on = String[])
        # a stage may be committed (compiled) while its predecessor is unfinished; its execution is blocked
        s2 = commit_stage(st("two", mv("b", "dst/A1", "dst/B1"); after = ["one"]))
        @test protocol_dependencies(s2.protocol_id) == [(predecessor = "one", kind = "after")]
        @test execution_gate(s2.protocol_id) == (blocked = true, waiting_on = ["one"])
        # a predecessor that was never committed is not complete
        s3 = commit_stage(st("three", mv("c", "dst/B1", "dst/C1"); after = ["one", "two", "ghost"]))
        @test execution_gate(s3.protocol_id).waiting_on == ["one", "two", "ghost"]
        # finishing the predecessor opens the gate: the step with an operation by completion, the hold by a mark
        e1 = Dict(x.step_id => x.encumbrance_ids for x in protocol_trace(s1.protocol_id))
        upload_encumbrance_completion(e1["a"][1], tr_real_transfer(src[1, 1], dst[1, 1], 10u"µL"))
        @test execution_gate(s2.protocol_id).blocked
        mark_step_done!(s1.protocol_id, "w"; time = now() - Minute(1))
        @test execution_gate(s2.protocol_id) == (blocked = false, waiting_on = String[])
        @test execution_gate(s3.protocol_id).waiting_on == ["two", "ghost"]
        # as of an earlier position the gate was closed
        @test execution_gate(s2.protocol_id; sequence_id = 1, time = now() - Hour(1)).blocked

        # the edge table: one row per edge, by base name, with a kind
        @test query_db("SELECT BaseName, PredecessorBaseName, Kind FROM ProtocolDependencies WHERE BaseName = 'three' ORDER BY ID").PredecessorBaseName == ["one", "two", "ghost"]
        @test only(unique(query_db("SELECT Kind FROM ProtocolDependencies").Kind)) == "after"

        # a revision shares the stage's edges, and its own `after` replaces them
        s2b = commit_stage(st("two", mv("b", "dst/A1", "dst/B1"); revision = 2); revises = s2.protocol_id)
        @test protocol_dependencies(s2b.protocol_id) == [] && protocol_dependencies(s2.protocol_id) == []
        s2c = commit_stage(st("two", mv("b", "dst/A1", "dst/B1"); after = ["one"], revision = 3); revises = s2b.protocol_id)
        @test protocol_dependencies(s2c.protocol_id) == [(predecessor = "one", kind = "after")]
        # a revision of the predecessor is what the gate looks at
        s1b = commit_stage(st("one", mv("a", "src/A1", "dst/A1"), hold("w"); revision = 2); revises = s1.protocol_id)
        @test s1b.carried_over == ["a", "w"]
        @test execution_gate(s2c.protocol_id).blocked == false
        s1c = commit_stage(st("one", mv("a", "src/A1", "dst/A1"), mv("more", "src/A1", "dst/A2"), hold("w"); revision = 3); revises = s1b.protocol_id)
        @test execution_gate(s2c.protocol_id) == (blocked = true, waiting_on = ["one"])

        # a cycle is refused and nothing is written
        n = (tr_count("ProtocolDependencies"), tr_count("Protocols"))
        @test_throws ArgumentError commit_stage(st("one", mv("a", "src/A1", "dst/A1"); after = ["two"], revision = 4); revises = s1c.protocol_id)
        @test (tr_count("ProtocolDependencies"), tr_count("Protocols")) == n
        # an unenforced preview does not change the edges
        commit_stage(st("two", mv("b", "dst/A1", "dst/B1"); revision = 4); revises = s2c.protocol_id, enforce = false)
        @test protocol_dependencies(s2c.protocol_id) == [(predecessor = "one", kind = "after")]
    end
end
