# Multi-stage experiments from a directory of protocol files, and `after` in the file format.

stage(name, steps...; after = String[], revision = 1) = Protocol(name, collect(Step, steps); roles = ["src", "dst"], after, revision)
pour(id, from, to, q) = opstep(id, :transfer; source = from, destination = to, quantity = q)

@testset "stages: the after field" begin
    p = stage("two", pour("a", "src/A1", "dst/A1", "10 µL"); after = ["one"])
    d = protocol_dict(p)
    @test d["after"] == ["one"] && !haskey(protocol_dict(stage("one", pour("a", "src/A1", "dst/A1", "10 µL"))), "after")
    @test protocol_from_dict(d) == p && protocol_from_dict(d).after == ["one"]
    @test protocol_hash(p) != protocol_hash(stage("two", pour("a", "src/A1", "dst/A1", "10 µL")))
    # a file without the field reads as before, and its hash does not change
    q = stage("one", pour("a", "src/A1", "dst/A1", "10 µL"))
    @test protocol_from_dict(protocol_dict(q)).after == String[] && !occursin("after", canonical_json(protocol_dict(q)))
    for bad in (Any[1], Any[""], Any["x", "x"], Any["two"], "one")
        dd = copy(d); dd["after"] = bad
        @test_throws ProtocolFormatError protocol_from_dict(dd)
    end
end

@testset "stages: order" begin
    a, b, c, d = (stage(n, pour("s", "src/A1", "dst/A1", "1 µL"); after = af) for (n, af) in
        (("a", String[]), ("b", ["a"]), ("c", ["a", "b"]), ("d", String[])))
    @test [p.name for p in stage_order([c, b, a, d])] == ["a", "b", "c", "d"]
    @test [p.name for p in stage_order([d, a])] == ["d", "a"] # no order between them: the given order
    @test [p.name for p in stage_order([c, d, b, a])] == ["d", "a", "b", "c"]
    @test_throws ProtocolFormatError stage_order([b])                         # unknown name
    @test_throws ProtocolFormatError stage_order([a, a])                      # name twice
    x, y, z = stage("x", pour("s", "src/A1", "dst/A1", "1 µL"); after = ["z"]), stage("y", pour("s", "src/A1", "dst/A1", "1 µL"); after = ["x"]),
              stage("z", pour("s", "src/A1", "dst/A1", "1 µL"); after = ["y"])
    err = try stage_order([x, y, z]) catch e e end
    @test err isa ProtocolFormatError && occursin("cycle", err.msg) && occursin("x -> z -> y -> x", err.msg)
end

@testset "stages: compile a directory without a database" begin
    mktempdir() do dir
        one = stage("one", pour("p1", "src/A1", "dst/A1", "300 µL"))
        two = stage("two", pour("p2", "dst/A1", "dst/B1", "200 µL"); after = ["one"])
        three = stage("three", pour("p3", "dst/B1", "dst/C1", "150 µL"); after = ["two"])
        for p in (three, one, two) # written in another order than they run
            write_protocol(dir, p)
        end
        write_protocol(dir, stage("one", pour("p1", "src/A1", "dst/A1", "1 µL"); revision = 0)) # an older revision is ignored
        write(joinpath(dir, "notes.json"), "{\"a\": 1}")
        write(joinpath(dir, "broken.json"), "{not json")
        write(joinpath(dir, "readme.txt"), "x")
        @test [p.name for p in read_stages(dir)] == ["one", "three", "two"]
        @test [p.revision for p in read_stages(dir)] == [1, 1, 1]
        roles, src, dst = sample_roles()
        cs = compile_directory(dir, roles)
        @test [c.protocol.name for c in cs] == ["one", "two", "three"] && all(succeeded, cs)
        # later stages compile against the state earlier ones leave: 300 -> 200 -> 150 µL moved in turn
        @test volume_estimate(stock(dst[3, 1])) ≈ 150u"µL" && volume_estimate(stock(dst[2, 1])) ≈ 50u"µL" && volume_estimate(stock(dst[1, 1])) ≈ 100u"µL"
        # a stage that needs more than its predecessors left is an error attributed to that stage
        write_protocol(dir, stage("four", pour("p4", "dst/C1", "dst/D1", "500 µL"); after = ["three"]))
        roles2, _, _ = sample_roles()
        cs2 = compile_directory(dir, roles2)
        @test [c.protocol.name for c in cs2] == ["one", "two", "three", "four"]
        @test succeeded(cs2[1]) && !succeeded(cs2[4]) && only(cs2[4].diagnostics).step_id == "p4"
        # a file target works too
        roles3, _, _ = sample_roles()
        @test all(c -> c.target isa FileTarget, compile_directory(dir, roles3; target = FileTarget))
        # structural errors
        write_protocol(dir, stage("five", pour("p5", "dst/C1", "dst/D1", "1 µL"); after = ["nowhere"]))
        @test_throws ProtocolFormatError compile_directory(dir, sample_roles()[1])
        @test_throws ArgumentError read_stages(joinpath(dir, "missing"))
        write(joinpath(dir, "bad.r1.json"), "{\"format\":\"chess-protocol\",\"format_version\":1,\"name\":\"bad\"}")
        err = try read_stages(dir) catch e e end
        @test err isa ProtocolFormatError && startswith(err.msg, "bad.r1.json")
    end
end
