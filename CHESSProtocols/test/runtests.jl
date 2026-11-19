using Test, CHESSProtocols, CHESSCore, Unitful

module ProtocolTestLab
using CHESSCore, Unitful
@reagent water "water" Liquid 18.015u"g/mol" 1.00u"g/mL" 962
@location_kind PWell2000 Symbol[] nothing nothing 2000u"µL" nothing nothing
@location_kind PPlate96 [:Plate] (8,12) :PWell2000 nothing "Test" "1"
end
CHESSCore.register_lab(ProtocolTestLab)

include("placeholders.jl")
register_step_type!(PlaceholderTransfer())
register_step_type!(SplitTransfer)

function sample_protocol(; revision = 1)
    Protocol("demo", [
        Step("s1", "placeholder_transfer", 1, Dict("source" => "src/A1", "destination" => "dst/B2",
                                                   "quantity" => 50, "unit" => "µL")),
        Step("s2", "placeholder_split", 1, Dict("source" => "src/A1", "destination" => "dst/B3",
                                                "quantity" => 100, "unit" => "µL")),
    ]; revision, description = "A demo protocol.", roles = [Role("src", description = "source plate"), "dst"])
end

function sample_roles()
    src = build_location(ProtocolTestLab.PPlate96, "source plate")
    dst = build_location(ProtocolTestLab.PPlate96, "target plate")
    deposit!(src[1, 1], 1000u"µL" * rgt"water")
    return Dict("src" => src, "dst" => dst), src, dst
end

@testset "canonical JSON" begin
    @test canonical_json(Dict("b" => 1, "a" => [true, nothing, 2.0, "x\"y\n"])) ==
          "{\"a\":[true,null,2.0,\"x\\\"y\\n\"],\"b\":1}"
    @test canonical_json(Dict("a" => Any[], "b" => Dict())) == "{\"a\":[],\"b\":{}}"
    @test occursin("\n  \"a\": 1", canonical_json(Dict("a" => 1); indent = 2))
    @test_throws ProtocolFormatError canonical_json(Dict("a" => NaN))
    @test_throws ProtocolFormatError canonical_json(Dict("a" => 1 + 2im))
end

@testset "protocol file format" begin
    p = sample_protocol()
    mktempdir() do dir
        h = write_protocol(dir, p)
        file = joinpath(dir, "demo.r1.json")
        @test isfile(file) && protocol_filename("demo", 1) == "demo.r1.json"
        q = read_protocol(file)
        @test q == p
        @test protocol_hash(q) == h == protocol_hash(p)
        @test q.steps[1].params["quantity"] === 50
        @test q.roles[1].description == "source plate"
        # hash depends on content only: reformatted file, same hash; changed content, different hash
        write(file, replace(read(file, String), "\n" => "\n\n"))
        @test protocol_hash(read_protocol(file)) == h
        @test protocol_hash(sample_protocol(revision = 2)) != h
        changed = Protocol("demo", [Step("s1", "placeholder_transfer", 1, Dict("source" => "src/A1"))]; roles = ["src"])
        @test protocol_hash(changed) != h
        # malformed
        write(file, "{not json")
        @test_throws ProtocolFormatError read_protocol(file)
        write(file, "{\"format\":\"chess-protocol\",\"format_version\":1,\"name\":\"x\",\"revision\":1}")
        @test_throws ProtocolFormatError read_protocol(file)
        write(file, "{\"format\":\"other\"}")
        @test_throws ProtocolFormatError read_protocol(file)
        write(file, "[1]")
        @test_throws ProtocolFormatError read_protocol(file)
    end
end

@testset "step type registry" begin
    @test_throws DuplicateRegistrationError register_step_type!(PlaceholderTransfer())
    @test_throws DuplicateRegistrationError register_step_type!(FunctionStepType("placeholder_split", 1))
    # a new version of the same name registers separately
    register_step_type!(FunctionStepType("placeholder_split", 2))
    @test step_type_versions("placeholder_split") == [1, 2]
    @test latest_step_version("placeholder_split") == 2
    @test get_step_type("placeholder_transfer", 1) isa PlaceholderTransfer
    @test_throws ArgumentError get_step_type("placeholder_transfer", 7)
    @test_throws ArgumentError get_step_type("nonexistent", 1)
    @test_throws ArgumentError latest_step_version("nonexistent")
    @test_throws ArgumentError register_step_type!(FunctionStepType("", 1))
    @test_throws ArgumentError register_step_type!(FunctionStepType("zero", 0))
end

@testset "location references" begin
    @test parse_locref("plate3/B2") == LocRef("plate3", ["B2"])
    @test parse_locref("room") == LocRef("room")
    @test parse_locref(Dict("role" => "p", "path" => ["A1"])) == LocRef("p", ["A1"])
    @test locref_string(LocRef("p", ["A1", "x"])) == "p/A1/x"
    @test_throws StepError parse_locref("a//b")
    @test_throws StepError parse_locref(3)
    @test_throws StepError parse_locref(Dict("path" => ["A1"]))
end

@testset "validation" begin
    @test isempty(validate_protocol(sample_protocol()))

    bad = Protocol("bad", [
        Step("a", "placeholder_transfer", 1, Dict("source" => "src/A1", "destination" => "nope/A1", "quantity" => 1, "unit" => "µL")),
        Step("a", "placeholder_transfer", 1, Dict("source" => "src/A1")),
        Step("c", "unregistered_type", 1),
        Step("d", "placeholder_transfer", 9),
        Step("e", "placeholder_transfer", 1, Dict("source" => "src", "destination" => "src", "quantity" => 1, "unit" => "furlongs")),
        Step("f", "placeholder_transfer", 1, Dict("source" => "src", "destination" => "src", "quantity" => 1, "unit" => "s")),
        Step("", "placeholder_transfer", 1),
    ]; roles = ["src", "src"])
    d = validate_protocol(bad)
    msgs = [x.message for x in d]
    @test any(occursin("role \"src\" is declared more than once", m) for m in msgs)
    @test any(occursin("role \"nope\" is not declared", m) for m in msgs)
    @test any(occursin("used more than once", m) for m in msgs)
    @test any(occursin("missing parameter", m) for m in msgs)
    @test any(occursin("\"unregistered_type\" is not registered", m) for m in msgs)
    @test any(occursin("no version 9", m) for m in msgs)
    @test any(occursin("unknown unit", m) for m in msgs)
    @test any(occursin("volume or a mass", m) for m in msgs)
    @test any(occursin("empty ID", m) for m in msgs)
    @test all(x -> x.step_id != "a" || x.path == ["a"], d)
    @test length(d) == 9
    @test occursin("errors", sprint(show, MIME("text/plain"), d))
    @test occursin("no errors", sprint(show, MIME("text/plain"), Diagnostics()))
end

@testset "memory target" begin
    roles, src, dst = sample_roles()
    t = MemoryTarget(roles)
    @test completion_source(t) === nothing
    @test start_state(t) === t.roles
    @test resolve_role(t, "src") === src
    @test resolve_role(t, "src", ["A1"]) === src[1, 1]
    @test_throws RoleError resolve_role(t, "missing")
    @test_throws RoleError resolve_role(t, "src", ["Z99"])

    # a duplicate name under one parent is ambiguous
    dup = build_location(ProtocolTestLab.PPlate96, "dup", (r, c) -> "same")
    @test_throws RoleError resolve_role(MemoryTarget(Dict("dup" => dup)), "dup", ["same"])

    i = accept!(t, Instruction(:transfer; source = LocRef("src", ["A1"]), destination = LocRef("dst", ["B2"]),
                               quantity = 100u"µL"))
    @test i == 1
    @test volume_estimate(stock(dst[2, 2])) ≈ 100u"µL"
    @test volume_estimate(stock(src[1, 1])) ≈ 900u"µL"
    record_trace!(t, i, SourceRef("s1", ["s1"], ["x@1"]))
    @test trace(t)[1].step_id == "s1"
    @test length(instructions(t)) == 1

    accept!(t, Instruction(:discard; source = LocRef("dst", ["B2"]), quantity = 40u"µL"))
    @test volume_estimate(stock(dst[2, 2])) ≈ 60u"µL"

    # an instruction that cannot be applied is not recorded
    @test_throws ArgumentError accept!(t, Instruction(:bogus))
    @test_throws ArgumentError accept!(t, Instruction(:transfer; source = LocRef("src", ["A1"])))
    @test_throws Exception accept!(t, Instruction(:discard; source = LocRef("dst", ["C1"]), quantity = 1u"µL"))
    @test length(instructions(t)) == 2
end

struct EmptyTarget <: LoweringTarget end
@testset "target interface defaults" begin
    t = EmptyTarget()
    @test_throws ArgumentError resolve_role(t, "r")
    @test_throws ArgumentError start_state(t)
    @test_throws ArgumentError accept!(t, Instruction(:x))
    @test_throws ArgumentError record_trace!(t, 1, SourceRef("s", ["s"], ["t@1"]))
    @test_throws ArgumentError completion_source(t)
    @test_throws ArgumentError instructions(t)
    @test_throws ArgumentError trace(t)
end

@testset "dry run" begin
    roles, src, dst = sample_roles()
    t = MemoryTarget(roles)
    d = dry_run(sample_protocol(), t)
    @test isempty(d)
    ins = instructions(t)
    @test [i.kind for i in ins] == [:transfer, :transfer, :transfer]
    @test volume_estimate(stock(dst[2, 2])) ≈ 50u"µL"
    @test volume_estimate(stock(dst[2, 3])) ≈ 100u"µL"
    @test volume_estimate(stock(src[1, 1])) ≈ 850u"µL"
    tr = trace(t)
    @test [x.step_id for x in tr] == ["s1", "s2", "s2"]
    @test tr[1].path == ["s1"]
    @test tr[2].path == ["s2", "s2.1"] && tr[3].path == ["s2", "s2.2"]
    @test tr[3].types == ["placeholder_split@1", "placeholder_transfer@1"]

    # collects every error, keeps going, and later steps see the state left by earlier ones
    roles, src, dst = sample_roles()
    t = MemoryTarget(roles)
    p = Protocol("errs", [
        Step("ok1", "placeholder_transfer", 1, Dict("source" => "src/A1", "destination" => "dst/A1", "quantity" => 600, "unit" => "µL")),
        Step("badparse", "placeholder_transfer", 1, Dict("source" => "src/A1")),
        Step("unbound", "placeholder_transfer", 1, Dict("source" => "src/A1", "destination" => "dst/Z9", "quantity" => 1, "unit" => "µL")),
        Step("notwell", "placeholder_transfer", 1, Dict("source" => "src", "destination" => "dst/A1", "quantity" => 1, "unit" => "µL")),
        Step("toomuch", "placeholder_split", 1, Dict("source" => "src/A1", "destination" => "dst/A2", "quantity" => 1000, "unit" => "µL")),
        Step("ok2", "placeholder_transfer", 1, Dict("source" => "src/A1", "destination" => "dst/A3", "quantity" => 100, "unit" => "µL")),
    ]; roles = ["src", "dst"])
    d = dry_run(p, t)
    byid = Dict(x.step_id => x for x in d)
    @test length(d) == 5
    @test byid["badparse"].pass == :parse && occursin("missing parameter", byid["badparse"].message)
    @test byid["unbound"].pass == :bind && byid["unbound"].path == ["unbound"]
    @test byid["notwell"].pass == :verify
    @test occursin("source must be a well", byid["notwell"].message)
    # errors inside a composite carry the composite path; both halves fail (400 µL left, 500 µL each)
    @test count(x -> x.step_id == "toomuch" && x.pass == :lower, d) == 2
    @test any(x -> x.path == ["toomuch", "toomuch.1"], d) && any(x -> x.path == ["toomuch", "toomuch.2"], d)
    @test length(instructions(t)) == 2
    @test volume_estimate(stock(dst[1, 1])) ≈ 600u"µL"
    @test volume_estimate(stock(dst[1, 3])) ≈ 100u"µL"

    # duplicate IDs and unknown types are reported too
    d = dry_run(Protocol("dups", [Step("a", "nope", 1), Step("a", "nope", 1), Step("", "nope", 1)]),
                MemoryTarget(Dict{String,Location}()))
    @test length(d) == 3

    # depth guard
    register_step_type!(FunctionStepType("placeholder_forever", 1;
        expand = (x, ctx) -> [child_step("placeholder_forever", 1)]))
    d = dry_run(Protocol("loop", [Step("x", "placeholder_forever", 1)]), MemoryTarget(Dict{String,Location}()))
    @test length(d) == 1 && occursin("deeper than", d[1].message)

    # emit! only in the lower pass; pass errors surface as diagnostics
    register_step_type!(FunctionStepType("placeholder_early_emit", 1; verify = (x, ctx) -> emit!(ctx, :move)))
    d = dry_run(Protocol("early", [Step("x", "placeholder_early_emit", 1)]), MemoryTarget(Dict{String,Location}()))
    @test d[1].pass == :verify && occursin("only be emitted in the lower pass", d[1].message)
end

@testset "file target" begin
    roles, src, dst = sample_roles()
    t = FileTarget(roles)
    @test completion_source(t) === nothing
    p = sample_protocol()
    @test isempty(dry_run(p, t))
    @test volume_estimate(stock(dst[2, 2])) ≈ 50u"µL" # compiles against real state like the memory target
    rec = file_record(t, p)
    h = rec["header"]
    @test h["protocol_hash"] == protocol_hash(p)
    @test h["protocol_name"] == "demo" && h["protocol_revision"] == 1
    @test h["step_types"] == ["placeholder_split@1", "placeholder_transfer@1"]
    @test h["start_state"]["src"]["kind"] == "PPlate96"
    @test h["start_state"]["src"]["children"] == 96
    ins = rec["instructions"]
    @test length(ins) == 3
    @test ins[1]["kind"] == "transfer" && ins[1]["step_id"] == "s1" && ins[1]["path"] == ["s1"]
    @test ins[1]["args"]["source"] == "src/A1" && ins[1]["args"]["destination"] == "dst/B2"
    @test ins[3]["path"] == ["s2", "s2.2"]
    mktempdir() do dir
        f = write_record(joinpath(dir, "rec.json"), t, p)
        back = read_record(f)
        @test back == rec
        @test back["instructions"][2]["args"]["quantity"] == string(50.0 * u"µL")
        write(joinpath(dir, "x.json"), "{\"header\":{}}")
        @test_throws ProtocolFormatError read_record(joinpath(dir, "x.json"))
    end
    # the start-state description is taken when the target is built
    @test h["start_state"]["dst"]["name"] == "target plate"
end
