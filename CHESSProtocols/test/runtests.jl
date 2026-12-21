using Test, CHESSProtocols, CHESSCore, Unitful

include("product_fixtures.jl")

module ProtocolTestLab
using CHESSCore, Unitful
import ..protocol_grid_labware, ..protocol_reader_instrument
const water = add_reagent!("water"; phase = :liquid, molar_mass = 18.015u"g/mol", density = 1.00u"g/mL", pubchemid = 962)
const PHumidity = add_attribute_kind!(:PHumidity, u"percent")
const PAbsorbance = add_read_kind!(:PAbsorbance; unit=u"percent")
const PPlate96 = protocol_grid_labware("PPlate96", 8, 12, "2000 µL"; interface = true)
const PReader = protocol_reader_instrument("PReader", "PReaderHead"; operations = ["record_read!", "transfer!"], reads = ["PAbsorbance"])
end
CHESSCore.register_lab(ProtocolTestLab)

include("placeholders.jl")
register_step_type!(PlaceholderTransfer())
register_step_type!(SplitTransfer)
for st in (PlaceholderOp, RequireSterile, TimeCourse, ReadWells)
    register_step_type!(st)
end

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
    dup = build_location("dup")
    for _ in 1:2
        move_into!(dup, build_location(ProtocolTestLab.PPlate96, "same"))
    end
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
    # attribute and read-kind arguments are written by name
    k = CHESSCore.AttributeKind(:Temperature, u"°C")
    @test CHESSProtocols._json_arg(k(37u"°C")) == Dict{String,Any}("kind" => "Temperature", "value" => "37°C")
    @test CHESSProtocols._json_arg(CHESSCore.ReadKind(:Absorbance, nothing, nothing)) == "Absorbance"
end
opstep(id, kind; args...) = Step(id, "placeholder_op", 1,
    Dict{String,Any}("kind" => string(kind), "args" => Dict{String,Any}(string(k) => v for (k, v) in args)))

function op_roles()
    src = build_location(ProtocolTestLab.PPlate96, "source plate")
    dst = build_location(ProtocolTestLab.PPlate96, "target plate")
    bench = build_location("bench")
    reader = build_location(ProtocolTestLab.PReader, "reader")
    deposit!(src[1, 1], 1000u"µL" * rgt"water")
    return Dict("src" => src, "dst" => dst, "bench" => bench, "reader" => reader), src, dst, bench, reader
end

@testset "instruction operations" begin
    roles, src, dst, bench, reader = op_roles()
    t = MemoryTarget(roles)
    ref(r, p...) = LocRef(r, collect(p))
    acc(kind; args...) = accept!(t, Instruction(kind; args...))

    acc(:transfer; source = ref("src", "A1"), destination = ref("dst", "A1"), quantity = 400u"µL", configuration = "manual")
    @test volume_estimate(stock(dst[1, 1])) ≈ 400u"µL"
    acc(:discard; source = ref("dst", "A1"), quantity = 100u"µL", class = :liquid, aseptic = false)
    @test volume_estimate(stock(dst[1, 1])) ≈ 300u"µL"
    @test !is_sterile(dst[1, 1])

    acc(:observe; location = ref("dst", "B1"), facet = :sterile, value = true)
    @test is_sterile(dst[2, 1])
    acc(:observe; location = ref("dst", "B2"), component = rgt"water", quantity = 250u"µL")
    @test volume_estimate(stock(dst[2, 2])) ≈ 250u"µL"
    acc(:transfer; source = ref("dst", "B2"), destination = ref("dst", "B1"), quantity = 50u"µL", aseptic = false)
    @test !is_sterile(dst[2, 1])

    acc(:lock; location = ref("dst"))
    @test is_locked(dst)
    @test_throws Exception acc(:move; child = ref("dst"), parent = ref("bench"))
    acc(:unlock; location = ref("dst"))
    acc(:move; child = ref("dst"), parent = ref("bench"))
    @test parent(dst) === bench
    acc(:move; child = ref("src"), parent = ref("bench"), lock = true)
    @test is_locked(src)

    acc(:activate; location = ref("dst"))
    @test is_active(dst)
    acc(:deactivate; location = ref("dst"))
    @test !is_active(dst)

    acc(:set_attribute; location = ref("dst"), attribute = ProtocolTestLab.PHumidity(40u"percent"))
    acc(:plan_read; location = ref("dst", "A1"), read = ProtocolTestLab.PAbsorbance)
    @test instructions(t)[end].kind === :plan_read

    # an instrument is checked against its performable operations
    acc(:plan_read; location = ref("dst", "A1"), read = ProtocolTestLab.PAbsorbance, instrument = ref("reader"))
    acc(:transfer; source = ref("dst", "B1"), destination = ref("dst", "C1"), quantity = 10u"µL", instrument = ref("reader"))
    n = length(instructions(t))
    @test_throws ArgumentError acc(:move; child = ref("src"), parent = ref("bench"), instrument = ref("reader"))
    @test_throws ArgumentError acc(:lock; location = ref("dst"), instrument = ref("reader"))
    @test_throws ArgumentError acc(:transfer; source = ref("dst", "A1"), destination = ref("dst", "C2"), quantity = 1u"µL", class = :gas)
    @test length(instructions(t)) == n

    # the operation of an instruction, for a target that records instead of applying
    fun, args, kw = instruction_operation(
        Instruction(:discard; source = "dst/A1", quantity = 1u"µL", class = :organism, aseptic = true), x -> x)
    @test fun === discard! && args == ("dst/A1", 1u"µL") && kw == (aseptic = true, class = Strain)
    @test instruction_operation(Instruction(:plan_read; location = "a", read = :r, unit = u"mL"), x -> x) ==
          (:plan_read, ("a", :r, u"mL"), NamedTuple())
    @test_throws ArgumentError instruction_operation(Instruction(:nonsense), x -> x)
end

@testset "compile: passes, intermediates and stamp" begin
    roles, src, dst = sample_roles()
    t = MemoryTarget(roles)
    p = sample_protocol()
    c = compile(p, t)
    @test c isa Compilation && succeeded(c) && isempty(c.diagnostics) && c.stop_after === :lower
    @test PASSES == (:parse, :bind, :expand, :verify, :lower)
    @test occursin("2 steps, 0 errors, through lower", sprint(show, c))

    # intermediates of every step after every pass
    r1, r2 = c.steps
    @test r1.type == "placeholder_transfer@1" && r1.passes == collect(PASSES) && r1.failed === nothing
    @test r1.parsed.quantity == 50u"µL" && r1.bound === r1.parsed
    @test isempty(r1.children) && r1.emitted == [1]
    @test r2.passes == [:parse, :bind, :expand, :verify] && isempty(r2.emitted)
    @test [x.step.id for x in r2.children] == ["s2.1", "s2.2"] && [x.emitted for x in r2.children] == [[2], [3]]
    @test r2.children[1].path == ["s2", "s2.1"] && r2.children[1].type == "placeholder_transfer@1"
    @test r2.children[1].step.params["quantity"] == 50.0

    # the stamp names the protocol, its hash and every step type version used, composites and expansions
    @test c.stamp.protocol_name == "demo" && c.stamp.protocol_revision == 1 && c.stamp.protocol_hash == protocol_hash(p)
    @test c.stamp.step_types == ["placeholder_split@1", "placeholder_transfer@1"]
    @test c.stamp.target == Dict{String,Any}()
    @test dry_run(p, MemoryTarget(sample_roles()[1])) == compile(p, MemoryTarget(sample_roles()[1])).diagnostics

    # the same protocol compiled twice against equal state gives the same instructions
    c2 = compile(p, MemoryTarget(sample_roles()[1]))
    @test instructions(c2.target) == instructions(c.target) && c2.stamp == c.stamp

    # stopping after a pass
    for (stop, passes) in ((:parse, [:parse]), (:bind, [:parse, :bind]), (:expand, [:parse, :bind, :expand]),
                           (:verify, [:parse, :bind, :expand, :verify]))
        roles, src, dst = sample_roles()
        cs = compile(p, MemoryTarget(roles); stop_after = stop)
        @test cs.stop_after === stop && !succeeded(cs) && isempty(cs.diagnostics)
        @test cs.steps[1].passes == passes
        @test isempty(instructions(cs.target)) && volume_estimate(stock(dst[2, 2])) == 0u"µL"
        @test length(cs.steps[2].children) == (stop === :parse || stop === :bind ? 0 : 2)
        stop === :bind && @test cs.steps[1].bound.quantity == 50u"µL"
        stop === :expand && @test cs.steps[2].children[1].passes == [:parse, :bind, :expand]
    end
    @test_throws ArgumentError compile(p, MemoryTarget(sample_roles()[1]); stop_after = :render)

    # failed passes are recorded on the step and the types of failed lookups are not stamped
    bad = Protocol("bad", [Step("a", "placeholder_transfer", 1, Dict("source" => "src/A1")),
                           Step("b", "nonexistent", 1),
                           Step("c", "placeholder_transfer", 1, Dict("source" => "src/A1", "destination" => "dst/Z9", "quantity" => 1, "unit" => "µL"))];
                   roles = ["src", "dst"])
    cb = compile(bad, MemoryTarget(sample_roles()[1]))
    @test !succeeded(cb) && length(cb.diagnostics) == 3
    @test [x.failed for x in cb.steps] == [:parse, :validate, :bind]
    @test cb.steps[1].parsed === nothing && cb.steps[3].parsed.quantity == 1u"µL" && cb.steps[3].bound === nothing
    @test cb.stamp.step_types == ["placeholder_transfer@1"]

    # only a target that stores compiles can commit, and only a clean compile
    @test_throws ArgumentError commit!(c)
    @test_throws ArgumentError commit!(cb)
end

@testset "verify: all errors with step attribution" begin
    roles, src, dst, bench, reader = op_roles()
    t = MemoryTarget(roles)
    ref(s) = s
    deposit!(dst[1, 2], 1900u"µL" * rgt"water")
    steps = [
        opstep("ok1", :transfer; source = "src/A1", destination = "dst/A1", quantity = "300 µL"),
        # capacity: dst/A2 holds 1900 µL of 2000 µL
        opstep("capacity", :transfer; source = "src/A1", destination = "dst/A2", quantity = "500 µL"),
        # amount: src/A3 is empty
        opstep("overdraw", :transfer; source = "src/A3", destination = "dst/A3", quantity = "5 µL"),
        # capability: the reader cannot move things
        opstep("capability", :move; child = "src", parent = "bench", instrument = "reader"),
        # a role the target does not bind
        Step("unbound", "placeholder_op", 1, Dict("kind" => "lock", "args" => Dict("location" => "ghost/A1"))),
        # a role the protocol does not declare
        opstep("undeclared", :lock; location = "nowhere"),
        # lock: a locked plate cannot move
        opstep("lock", :lock; location = "dst"),
        opstep("locked_move", :move; child = "dst", parent = "bench"),
        # sterility: a non-aseptic transfer clears the flag, so the check that follows fails
        opstep("sterile_obs", :observe; location = "dst/B1", facet = "sterile", value = true),
        opstep("require_ok", :lock; location = "src"),
        Step("check_sterile", "placeholder_require_sterile", 1, Dict("location" => "dst/B1")),
        opstep("break_sterile", :transfer; source = "src/A1", destination = "dst/B1", quantity = "10 µL", aseptic = false),
        Step("check_unsterile", "placeholder_require_sterile", 1, Dict("location" => "dst/B1")),
        # parse and unknown parameters
        Step("noparse", "placeholder_op", 1, Dict("args" => Dict())),
        opstep("ok2", :transfer; source = "src/A1", destination = "dst/C1", quantity = "100 µL"),
    ]
    p = Protocol("errors", steps; roles = ["src", "dst", "bench", "reader", "ghost"])
    c = compile(p, t)
    @test !succeeded(c)
    byid = Dict(x.step_id => x for x in c.diagnostics)
    @test sort(collect(keys(byid))) == sort(["capacity", "overdraw", "capability", "unbound", "undeclared", "locked_move",
                                              "check_unsterile", "noparse"])
    @test length(c.diagnostics) == 8
    @test all(x -> x.path == [x.step_id], c.diagnostics)
    @test byid["capacity"].pass == :lower && byid["overdraw"].pass == :lower && byid["capability"].pass == :lower
    @test occursin("cannot perform", byid["capability"].message)
    @test byid["unbound"].pass == :bind && occursin("ghost", byid["unbound"].message)
    @test byid["undeclared"].pass == :parse && occursin("not declared", byid["undeclared"].message)
    @test byid["locked_move"].pass == :lower
    @test byid["check_unsterile"].pass == :verify && occursin("not sterile", byid["check_unsterile"].message)
    @test byid["noparse"].pass == :parse
    # the diagnostics are in step order, and the steps that succeeded left their state behind
    @test [x.step_id for x in c.diagnostics] == ["capacity", "overdraw", "capability", "unbound", "undeclared",
                                                "locked_move", "check_unsterile", "noparse"]
    @test volume_estimate(stock(dst[1, 1])) ≈ 300u"µL" && volume_estimate(stock(dst[3, 1])) ≈ 100u"µL"
    @test volume_estimate(stock(dst[1, 2])) ≈ 1900u"µL"
    @test volume_estimate(stock(dst[2, 1])) ≈ 10u"µL"
    @test is_locked(dst) && is_locked(src)
    @test length(instructions(t)) == 6
    @test [x.step_id for x in trace(t)] == ["ok1", "lock", "sterile_obs", "require_ok", "break_sterile", "ok2"]
    # the failed steps are on the records, with the pass that rejected them
    failed = Dict(r.step.id => r.failed for r in c.steps if r.failed !== nothing)
    @test failed["check_unsterile"] === :verify && failed["capacity"] === :lower && failed["unbound"] === :bind
end

@testset "composite errors carry the expansion path" begin
    roles, src, dst, bench, reader = op_roles()
    p = Protocol("tc", [Step("tc1", "placeholder_time_course", 1, Dict("plate" => "dst", "count" => 2)),
                        Step("tc2", "placeholder_time_course", 1, Dict("plate" => "src", "count" => 1))]; roles = ["src", "dst"])
    c = compile(p, MemoryTarget(roles))
    @test succeeded(c) && length(instructions(c.target)) == 3 * 96
    @test c.stamp.step_types == ["placeholder_read_wells@1", "placeholder_time_course@1"]
    @test [x.step_id for x in trace(c.target)][[1, 96, 97, 192, 193]] == ["tc1", "tc1", "tc1", "tc1", "tc2"]
    @test trace(c.target)[97].path == ["tc1", "tc1.2"] && length(c.steps[1].children[2].emitted) == 96
    @test c.steps[1].children[2].emitted[1] == 97
    bad = compile(Protocol("tc", [Step("tc1", "placeholder_time_course", 1, Dict("plate" => "ghost", "count" => 2))]; roles = ["src"]),
                  MemoryTarget(roles))
    @test length(bad.diagnostics) == 1 && bad.diagnostics[1].pass == :expand && bad.diagnostics[1].path == ["tc1"]
end

include("steptypes.jl")
include("recipes.jl")
include("render.jl")
ARGS == ["steps"] && exit(0) # development: run only the step type tests

include("database_target.jl")
include("trace.jl")
include("stages.jl")
