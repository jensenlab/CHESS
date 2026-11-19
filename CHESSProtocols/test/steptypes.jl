# Version 1 step types: valid, invalid and expansion tests for every type, then the golden protocols.

module StepTestLab
using CHESSCore, Unitful
@reagent stwater "step water" Liquid 18.015u"g/mol" 1.00u"g/mL" 962
@reagent stsalt "step salt" Solid 58.44u"g/mol" 2.16u"g/mL" 5234
@reagent stbuffer "step buffer" Solid 120.0u"g/mol" 1.5u"g/mL" 6000
@reagent stacid "step acid" Liquid 36.46u"g/mol" 1.20u"g/mL" 313
@organism STEcoli "Escherichia" "coli" "K12"
@attribute Temperature u"°C"
@attribute Pressure u"atm"
@attribute LinearShaking u"Hz"
@location_kind STWell50 Symbol[] nothing nothing 50000u"µL" nothing nothing
@location_kind STWell1L Symbol[] nothing nothing 1000000u"µL" nothing nothing
@location_kind STWell2 Symbol[] nothing nothing 2000u"µL" nothing nothing
@location_kind STTube [:Tube] (1, 1) :STWell50 nothing "Test" "tube"
@location_kind STFlask [:Flask] (1, 1) :STWell1L nothing "Test" "flask"
@location_kind STPlate [:Plate] (4, 6) :STWell2 nothing "Test" "plate"
@location_kind STSpace Symbol[] nothing nothing nothing nothing nothing
end
CHESSCore.register_lab(StepTestLab)

const SL = StepTestLab

# Roles for the step tests: a few vessels, a plate, and spaces to move things between.
function step_roles()
    r = Dict{String,Location}(
        "water" => build_location(SL.STFlask, "water"), "salt" => build_location(SL.STTube, "salt"),
        "buffer" => build_location(SL.STTube, "buffer"), "acid" => build_location(SL.STTube, "acid"),
        "a" => build_location(SL.STFlask, "a"), "b" => build_location(SL.STFlask, "b"),
        "t1" => build_location(SL.STTube, "t1"), "t2" => build_location(SL.STTube, "t2"), "t3" => build_location(SL.STTube, "t3"),
        "waste" => build_location(SL.STFlask, "waste"), "culture" => build_location(SL.STTube, "culture"),
        "plate" => build_location(SL.STPlate, "plate"), "bench" => build_location(SL.STSpace, "bench"),
        "incubator" => build_location(SL.STSpace, "incubator"), "centrifuge" => build_location(SL.STSpace, "centrifuge"),
        "autoclave" => build_location(SL.STSpace, "autoclave"), "freezer" => build_location(SL.STSpace, "freezer"),
        "reader" => build_location(ProtocolTestLab.PReader, "reader"), "gstock" => build_location(SL.STTube, "glycerol stock"),
    )
    deposit!(r["water"][1, 1], 900u"mL" * rgt"stwater")
    deposit!(r["salt"][1, 1], 20u"g" * rgt"stsalt")
    deposit!(r["buffer"][1, 1], 30u"g" * rgt"stbuffer")
    deposit!(r["acid"][1, 1], 20u"mL" * rgt"stacid")
    observe!(r["gstock"][1, 1], rgt"stwater", 500u"µL")
    observe!(r["gstock"][1, 1], org"STEcoli", 5u"OD*mL")
    move_into!(r["freezer"], r["gstock"])
    return r
end
const ROLE_NAMES = ["water", "salt", "buffer", "acid", "a", "b", "t1", "t2", "t3", "waste", "culture", "plate", "bench",
                    "incubator", "centrifuge", "autoclave", "freezer", "reader", "gstock"]

STEPS_PROTOCOL(steps) = Protocol("steps", steps; roles = ROLE_NAMES)
ST(id, type; version = 1, params...) = Step(id, type, version, Dict{String,Any}(String(k) => v for (k, v) in params))

# Compile `steps` against fresh roles. Returns the compilation, the roles and the target.
function run_steps(steps; roles = step_roles(), setup = nothing)
    isnothing(setup) || setup(roles)
    t = MemoryTarget(roles)
    c = compile(STEPS_PROTOCOL(steps), t)
    return c, roles, t
end

# The same step compiled alone, to read its diagnostics.
function messages(step; roles = step_roles(), setup = nothing)
    c, _, _ = run_steps([step]; roles, setup)
    return [d.message for d in c.diagnostics], c
end

# An instruction as (kind, a few of its arguments) for golden comparison.
function brief(i::Instruction)
    a = i.args
    k = i.kind
    L(x) = locref_string(x)
    Q(x) = quantity_string(x)
    if k === :transfer
        t = (k, L(a["source"]), L(a["destination"]), Q(a["quantity"]))
        return haskey(a, "class") ? (t..., a["class"]) : t
    elseif k === :discard
        t = (k, L(a["source"]), Q(a["quantity"]))
        return haskey(a, "class") ? (t..., a["class"]) : t
    elseif k === :move
        return (k, L(a["child"]), L(a["parent"]))
    elseif k in (:lock, :unlock, :activate, :deactivate)
        return (k, L(a["location"]))
    elseif k === :set_attribute
        return (k, L(a["location"]), string(attribute_kind(a["attribute"]).name), string(a["attribute"]))
    elseif k === :observe
        return haskey(a, "facet") ? (k, L(a["location"]), a["facet"], a["value"]) : (k, L(a["location"]), Q(a["quantity"]))
    elseif k === :plan_read
        return (k, L(a["location"]))
    end
    return (k,)
end
briefs(t) = [brief(i) for i in instructions(t)]
vol(w) = volume_estimate(stock(w))

@testset "step types are registered" begin
    names = sort(unique(first.(keys(CHESSProtocols.step_type_registry))))
    for n in ("transfer", "discard", "move", "set_environment", "activate", "lock", "observe", "plan_read", "hold", "manual_mark",
              "weigh_in", "bring_to_volume", "make_solution", "dilute_to_concentration", "serial_dilution", "decant", "centrifuge",
              "wash", "lyophilize", "inoculate", "start_culture", "read_plate", "kinetic_read", "autoclave", "load_deck", "pourcast")
        @test n in names
        @test step_type_versions(n) == [1]
    end
    @test length(STEP_TYPES_V1) == 26
    register_step_types_v1!() # registering again changes nothing
    @test length(STEP_TYPES_V1) == length(unique(step_type_name.(STEP_TYPES_V1)))
    @test_throws DuplicateRegistrationError register_step_type!(STEP_TYPES_V1[1])
end

@testset "quantity parameters" begin
    @test parse_quantity("50 µL") == 50u"µL"
    @test parse_quantity("1.5e-3 g") == 1.5e-3u"g"
    @test parse_quantity("2 OD*mL") == 2u"OD*mL"
    @test parse_quantity(3u"mL") == 3u"mL"
    @test_throws StepError parse_quantity("fifty")
    @test_throws StepError parse_quantity("5 furlongs")
    @test_throws StepError parse_quantity(5)
    q = 0.1 + 0.2
    @test parse_quantity(quantity_string(q * u"mL")) == q * u"mL" # written in full, read back exactly
end

@testset "operation steps: transfer and discard" begin
    c, r, t = run_steps([
        ST("x1", "transfer"; source = "water/A1", destination = "a/A1", quantity = "100 mL"),
        ST("x2", "transfer"; source = "salt/A1", destination = "a/A1", quantity = "2 g", aseptic = false, configuration = "manual"),
        ST("x3", "discard"; source = "a/A1", quantity = "10 mL", class = "liquid", aseptic = true),
        ST("x4", "transfer"; source = "a/A1", destination = "b/A1", quantity = "20 mL", class = "solution", instrument = "reader"),
    ])
    @test succeeded(c)
    @test briefs(t) == [(:transfer, "water/A1", "a/A1", "100 mL"), (:transfer, "salt/A1", "a/A1", "2 g"),
                        (:discard, "a/A1", "10 mL", :liquid), (:transfer, "a/A1", "b/A1", "20 mL", :solution)]
    i2 = instructions(t)[2]
    @test i2.args["aseptic"] === false && i2.args["configuration"] == "manual"
    @test instructions(t)[4].args["instrument"] == LocRef("reader")
    @test vol(r["b"][1, 1]) > 0u"mL" && is_sterile(r["a"][1, 1]) == false
    @test c.stamp.step_types == ["discard@1", "transfer@1"]

    bad(step) = first(messages(step))
    @test any(occursin("missing parameter \"destination\"", m) for m in bad(ST("x", "transfer"; source = "water/A1", quantity = "1 mL")))
    @test any(occursin("unknown parameter \"volume\"", m) for m in bad(ST("x", "transfer"; source = "water/A1", destination = "a/A1", quantity = "1 mL", volume = 1)))
    @test any(occursin("must be a volume, a mass or a biomass", m) for m in bad(ST("x", "transfer"; source = "water/A1", destination = "a/A1", quantity = "1 s")))
    @test any(occursin("class \"solid\" must be a mass", m) for m in bad(ST("x", "transfer"; source = "water/A1", destination = "a/A1", quantity = "1 mL", class = "solid")))
    @test any(occursin("must be one of liquid, solid", m) for m in bad(ST("x", "transfer"; source = "water/A1", destination = "a/A1", quantity = "1 mL", class = "gas")))
    @test any(occursin("not declared", m) for m in bad(ST("x", "transfer"; source = "nowhere/A1", destination = "a/A1", quantity = "1 mL")))
    @test any(occursin("must be a well", m) for m in bad(ST("x", "transfer"; source = "water", destination = "a/A1", quantity = "1 mL")))
    @test any(occursin("aseptic", m) for m in bad(ST("x", "transfer"; source = "water/A1", destination = "a/A1", quantity = "1 mL", aseptic = "yes")))
    # an instrument that cannot discard
    @test any(occursin("cannot perform", m) for m in bad(ST("x", "discard"; source = "water/A1", quantity = "1 mL", instrument = "reader")))
    # not enough to remove
    @test any(occursin("1 mL", m) || occursin("exceed", m) || occursin("holds", m) for m in bad(ST("x", "discard"; source = "a/A1", quantity = "1 mL")))
end

@testset "operation steps: move, lock, activate" begin
    c, r, t = run_steps([
        ST("m1", "move"; child = "a", parent = "bench"),
        ST("m2", "move"; child = "b", parent = "bench", lock = true),
        ST("l1", "lock"; location = "a"),
        ST("l2", "lock"; location = "a", locked = false),
        ST("v1", "activate"; location = "centrifuge"),
        ST("v2", "activate"; location = "centrifuge", active = false),
    ])
    @test succeeded(c)
    @test briefs(t) == [(:move, "a", "bench"), (:move, "b", "bench"), (:lock, "a"), (:unlock, "a"),
                        (:activate, "centrifuge"), (:deactivate, "centrifuge")]
    @test parent(r["a"]) === r["bench"] && is_locked(r["b"]) && !is_locked(r["a"]) && !is_active(r["centrifuge"])
    # a locked location cannot be moved; a well cannot be moved at all
    msgs, _ = messages(ST("m", "move"; child = "b", parent = "incubator"); setup = r -> (move_into!(r["bench"], r["b"], true)))
    @test length(msgs) == 1
    msgs, _ = messages(ST("m", "move"; child = "a/A1", parent = "bench"))
    @test length(msgs) == 1
    @test any(occursin("missing parameter \"parent\"", m) for m in first(messages(ST("m", "move"; child = "a"))))
    @test any(occursin("must be true or false", m) for m in first(messages(ST("m", "lock"; location = "a", locked = "no"))))
    @test any(occursin("missing parameter \"location\"", m) for m in first(messages(ST("m", "activate"))))
end

@testset "operation steps: set_environment" begin
    c, r, t = run_steps([ST("e1", "set_environment"; location = "incubator", attribute = "Temperature", value = "37 °C")])
    @test succeeded(c)
    @test briefs(t)[1][1:3] == (:set_attribute, "incubator", "Temperature")
    @test environment(r["incubator"])[:Temperature] !== nothing
    @test any(occursin("unknown attribute \"Warmth\"", m) for m in first(messages(ST("e", "set_environment"; location = "incubator", attribute = "Warmth", value = "1 °C"))))
    @test any(occursin("does not match the unit", m) for m in first(messages(ST("e", "set_environment"; location = "incubator", attribute = "Temperature", value = "5 mL"))))
    @test any(occursin("missing parameter \"value\"", m) for m in first(messages(ST("e", "set_environment"; location = "incubator", attribute = "Temperature"))))
end

@testset "operation steps: observe" begin
    c, r, t = run_steps([
        ST("o1", "observe"; location = "a/A1", component = "stwater", quantity = "5 mL"),
        ST("o2", "observe"; location = "a/A1", facet = "sterile", value = true),
        ST("o3", "observe"; location = "b", facet = "sterile", value = true),
        ST("o4", "observe"; location = "bench", facet = "active", value = true),
        ST("o5", "observe"; location = "a/A1", component = "STEcoli", quantity = "2 OD*mL"),
    ])
    @test succeeded(c)
    @test briefs(t)[1:4] == [(:observe, "a/A1", "5 mL"), (:observe, "a/A1", :sterile, true), (:observe, "b", :sterile, true), (:observe, "bench", :active, true)]
    @test vol(r["a"][1, 1]) ≈ 5u"mL" && is_sterile(r["b"][1, 1]) && is_active(r["bench"])
    @test any(occursin("either \"facet\" and \"value\" or", m) for m in first(messages(ST("o", "observe"; location = "a/A1"))))
    @test any(occursin("either \"facet\" and \"value\" or", m) for m in first(messages(ST("o", "observe"; location = "a/A1", facet = "sterile", value = true, component = "stwater", quantity = "1 mL"))))
    @test any(occursin("not a registered reagent or organism", m) for m in first(messages(ST("o", "observe"; location = "a/A1", component = "nothing", quantity = "1 mL"))))
    @test any(occursin("does not suit a Liquid", m) for m in first(messages(ST("o", "observe"; location = "a/A1", component = "stwater", quantity = "1 g"))))
    @test any(occursin("must be one of sterile, locked, active", m) for m in first(messages(ST("o", "observe"; location = "a/A1", facet = "clean", value = true))))
    @test any(occursin("must be a well", m) for m in first(messages(ST("o", "observe"; location = "a", component = "stwater", quantity = "1 mL"))))
end

@testset "operation steps: plan_read" begin
    c, r, t = run_steps([
        ST("r1", "plan_read"; location = "plate/A1", read = "PAbsorbance"),
        ST("r2", "plan_read"; location = "plate/A2", read = "PAbsorbance", unit = "percent", instrument = "reader"),
    ])
    @test succeeded(c)
    @test briefs(t) == [(:plan_read, "plate/A1"), (:plan_read, "plate/A2")]
    @test instructions(t)[2].args["unit"] == u"percent"
    @test any(occursin("unknown read kind", m) for m in first(messages(ST("r", "plan_read"; location = "plate/A1", read = "pH"))))
    @test any(occursin("must be a well", m) for m in first(messages(ST("r", "plan_read"; location = "plate", read = "PAbsorbance"))))
    @test any(occursin("unknown unit", m) for m in first(messages(ST("r", "plan_read"; location = "plate/A1", read = "PAbsorbance", unit = "blorps"))))
    @test any(occursin("cannot perform", m) for m in first(messages(ST("r", "plan_read"; location = "plate/A1", read = "PAbsorbance", instrument = "bench"))))
end

@testset "hold and manual mark" begin
    c, r, t = run_steps([
        ST("s1", "transfer"; source = "water/A1", destination = "a/A1", quantity = "10 mL"),
        ST("h1", "hold"; after = "s1", before = "s3", min = "20 min", max = "1 h"),
        ST("h2", "hold"; after = "s1", min = "16 h"),
        ST("k1", "manual_mark"; text = "Stir until dissolved."),
        ST("s3", "transfer"; source = "water/A1", destination = "a/A1", quantity = "10 mL"),
    ])
    @test succeeded(c)
    @test length(instructions(t)) == 2 # neither form emits an operation
    rec = Dict(x.step.id => x for x in c.steps)
    @test rec["h1"].bound == (after = "s1", before = "s3", min = 20u"minute", max = 1u"hr") ||
          (rec["h1"].bound.after == "s1" && rec["h1"].bound.min == 20u"minute" && rec["h1"].bound.max == 1u"hr")
    @test rec["h2"].bound.before === nothing && rec["h2"].bound.max === nothing
    @test rec["h1"].passes == collect(PASSES) && isempty(rec["h1"].emitted)
    @test rec["k1"].bound.text == "Stir until dissolved."
    msgs(step) = first(messages(step; setup = nothing))
    withs1(h) = ((roles = step_roles(); t = MemoryTarget(roles);
                  c = compile(STEPS_PROTOCOL([ST("s1", "manual_mark"; text = "x"), h, ST("s3", "manual_mark"; text = "y")]), t);
                  [d.message for d in c.diagnostics]))
    @test any(occursin("needs \"min\", \"max\" or both", m) for m in withs1(ST("h", "hold"; after = "s1")))
    @test any(occursin("must not exceed", m) for m in withs1(ST("h", "hold"; after = "s1", min = "2 h", max = "1 h")))
    @test any(occursin("must not be negative", m) for m in withs1(ST("h", "hold"; after = "s1", min = "-1 h")))
    @test any(occursin("must be a duration", m) for m in withs1(ST("h", "hold"; after = "s1", min = "5 mL")))
    @test any(occursin("against itself", m) for m in withs1(ST("h", "hold"; after = "s1", before = "s1", min = "1 h")))
    @test any(occursin("\"nope\", which is not in the protocol", m) for m in withs1(ST("h", "hold"; after = "nope", min = "1 h")))
    @test any(occursin("\"nope\", which is not in the protocol", m) for m in withs1(ST("h", "hold"; after = "s1", before = "nope", min = "1 h")))
    @test any(occursin("comes later", m) for m in withs1(ST("h", "hold"; after = "s3", before = "s1", min = "1 h")))
    @test any(occursin("missing parameter \"after\"", m) for m in withs1(ST("h", "hold"; min = "1 h")))
    @test any(occursin("missing parameter \"text\"", m) for m in withs1(ST("h", "manual_mark")))
    @test isempty(validate_protocol(STEPS_PROTOCOL([ST("s1", "manual_mark"; text = "x"), ST("h", "hold"; after = "s1", min = "1 h")])))
end

# ---- composites ----

diag_messages(c) = [d.message for d in c.diagnostics]
anymsg(c, s) = any(occursin(s, m) for m in diag_messages(c))
qty(i::Instruction) = i.args["quantity"]

@testset "weigh_in and bring_to_volume" begin
    c, r, t = run_steps([
        ST("w", "weigh_in"; source = "salt/A1", destination = "a/A1", mass = "2 g"),
        ST("f", "weigh_in"; source = "salt/A1", destination = "a/A1", mass = "1 g", aseptic = false),
        ST("v", "bring_to_volume"; destination = "a/A1", diluent = "water/A1", volume = "100 mL"),
    ])
    @test succeeded(c)
    @test briefs(t)[1:2] == [(:transfer, "salt/A1", "a/A1", "2 g"), (:transfer, "salt/A1", "a/A1", "1 g")]
    @test instructions(t)[2].args["aseptic"] === false
    @test instructions(t)[3].args["source"] == LocRef("water", ["A1"])
    # the diluent amount is the target minus the volume estimate before the transfer (3 g of salt occupy about 1.4 mL)
    @test length(instructions(t)) == 3 && 98u"mL" < qty(instructions(t)[3]) < 99u"mL"
    @test [x.step_id for x in trace(t)] == ["w", "f", "v"] && trace(t)[3].path == ["v", "v.1"]
    @test c.stamp.step_types == ["bring_to_volume@1", "transfer@1", "weigh_in@1"]
    # the amount is computed from the planned state: a second run from a different state differs
    c2, r2, t2 = run_steps([ST("v", "bring_to_volume"; destination = "a/A1", diluent = "water/A1", volume = "100 mL")];
                           setup = r -> deposit!(r["a"][1, 1], 40u"mL" * rgt"stwater"))
    @test qty(instructions(t2)[1]) ≈ 60u"mL"
    # already at the volume: nothing to add; above it: an error
    c3, _, t3 = run_steps([ST("v", "bring_to_volume"; destination = "a/A1", diluent = "water/A1", volume = "40 mL")];
                          setup = r -> deposit!(r["a"][1, 1], 40u"mL" * rgt"stwater"))
    @test succeeded(c3) && isempty(instructions(t3)) && length(c3.steps[1].children) == 0
    c4, _, _ = run_steps([ST("v", "bring_to_volume"; destination = "a/A1", diluent = "water/A1", volume = "10 mL")];
                         setup = r -> deposit!(r["a"][1, 1], 40u"mL" * rgt"stwater"))
    @test anymsg(c4, "already holds") && c4.diagnostics[1].pass == :expand
    # invalid
    @test any(occursin("must be a mass", m) for m in first(messages(ST("w", "weigh_in"; source = "salt/A1", destination = "a/A1", mass = "2 mL"))))
    @test any(occursin("missing parameter \"destination\"", m) for m in first(messages(ST("w", "weigh_in"; source = "salt/A1", mass = "2 g"))))
    @test any(occursin("must be a volume", m) for m in first(messages(ST("v", "bring_to_volume"; destination = "a/A1", diluent = "water/A1", volume = "2 g"))))
    @test any(occursin("must be a well", m) for m in first(messages(ST("v", "bring_to_volume"; destination = "a", diluent = "water/A1", volume = "2 mL"))))
    @test any(occursin("unknown parameter", m) for m in first(messages(ST("v", "bring_to_volume"; destination = "a/A1", diluent = "water/A1", volume = "2 mL", extra = 1))))
end

@testset "make_solution" begin
    c, r, t = run_steps([ST("ms", "make_solution"; vessel = "a/A1", solutes = [Dict("source" => "salt/A1", "mass" => "5.844 g"),
                                                                              Dict("source" => "buffer/A1", "mass" => "3 g")],
                            diluent = "water/A1", volume = "100 mL", initial_volume = "90 mL")])
    @test succeeded(c)
    b = briefs(t)
    @test b[1:3] == [(:transfer, "water/A1", "a/A1", "90 mL"), (:transfer, "salt/A1", "a/A1", "5.844 g"), (:transfer, "buffer/A1", "a/A1", "3 g")]
    @test length(b) == 4 && b[4][1:3] == (:transfer, "water/A1", "a/A1")
    # solutes dissolved in an existing liquid add no volume to the estimate, so the remainder is the plain difference
    @test qty(instructions(t)[4]) ≈ 10u"mL"
    @test vol(r["a"][1, 1]) ≈ 100u"mL"
    @test concentration(stock(r["a"][1, 1]), rgt"stsalt") ≈ 5.844u"g" / 100u"mL" rtol = 1e-6
    @test [x.path for x in trace(t)][[1, 2, 4]] == [["ms", "ms.1"], ["ms", "ms.2", "ms.2.1"], ["ms", "ms.4", "ms.4.1"]]
    @test c.stamp.step_types == ["bring_to_volume@1", "make_solution@1", "transfer@1", "weigh_in@1"]
    # without an initial volume the solutes go in first
    c2, r2, t2 = run_steps([ST("ms", "make_solution"; vessel = "a/A1", solutes = [Dict("source" => "salt/A1", "mass" => "2 g")],
                               diluent = "water/A1", volume = "50 mL")])
    @test succeeded(c2) && briefs(t2)[1] == (:transfer, "salt/A1", "a/A1", "2 g") &&
          qty(instructions(t2)[2]) ≈ 50u"mL" - 2u"g" / 2.16u"g/mL"
    # invalid
    base = Dict(:vessel => "a/A1", :diluent => "water/A1", :volume => "50 mL")
    mk(; kw...) = ST("ms", "make_solution"; merge(base, Dict(kw))...)
    @test any(occursin("missing parameter \"solutes\"", m) for m in first(messages(mk())))
    @test any(occursin("must not be empty", m) for m in first(messages(mk(solutes = []))))
    @test any(occursin("solutes[2].mass", m) for m in first(messages(mk(solutes = [Dict("source" => "salt/A1", "mass" => "1 g"), Dict("source" => "salt/A1", "mass" => "1 mL")]))))
    @test any(occursin("unknown field \"volume\"", m) for m in first(messages(mk(solutes = [Dict("source" => "salt/A1", "mass" => "1 g", "volume" => 1)]))))
    @test any(occursin("must be an object", m) for m in first(messages(mk(solutes = ["salt"]))))
    @test any(occursin("initial_volume", m) for m in first(messages(mk(solutes = [Dict("source" => "salt/A1", "mass" => "1 g")], initial_volume = "60 mL"))))
    # a solute that is not there is found when it is weighed, and the step reports the composite path
    c3, _, _ = run_steps([mk(solutes = [Dict("source" => "salt/A1", "mass" => "500 g")])])
    @test !succeeded(c3) && c3.diagnostics[1].path[1:2] == ["ms", "ms.1"]
end

@testset "dilute_to_concentration" begin
    # concentrated acid, pure liquid: 1.2 g/mL at 36.46 g/mol is 32.91 M
    c, r, t = run_steps([ST("d", "dilute_to_concentration"; source = "acid/A1", destination = "a/A1", diluent = "water/A1",
                            reagent = "stacid", concentration = "1 mol/L", volume = "50 mL")])
    @test succeeded(c)
    v1 = 50u"mL" * 1u"mol/L" * 36.46u"g/mol" / (1.2u"g/mL")
    @test briefs(t)[1][1:3] == (:transfer, "acid/A1", "a/A1") && qty(instructions(t)[1]) ≈ v1
    @test briefs(t)[2][1:3] == (:transfer, "water/A1", "a/A1") && qty(instructions(t)[2]) ≈ 50u"mL" - v1
    @test vol(r["a"][1, 1]) ≈ 50u"mL"
    @test Unitful.uconvert(Unitful.NoUnits, get(liquids(stock(r["a"][1, 1])), rgt"stacid", 0u"mL") / vol(r["a"][1, 1])) ≈ v1 / 50u"mL"
    # a percentage of a liquid
    c2, r2, t2 = run_steps([ST("d", "dilute_to_concentration"; source = "acid/A1", destination = "a/A1", diluent = "water/A1",
                               reagent = "stacid", concentration = "10 percent", volume = "50 mL")])
    @test succeeded(c2) && qty(instructions(t2)[1]) ≈ 5u"mL" && qty(instructions(t2)[2]) ≈ 45u"mL"
    # a mass concentration of a dissolved solid
    setup = r -> (deposit!(r["b"][1, 1], 90u"mL" * rgt"stwater"); deposit!(r["b"][1, 1], 10u"g" * rgt"stsalt"))
    c3, r3, t3 = run_steps([ST("d", "dilute_to_concentration"; source = "b/A1", destination = "a/A1", diluent = "water/A1",
                               reagent = "stsalt", concentration = "20 g/L", volume = "10 mL")]; setup)
    c1 = 10u"g" / 90u"mL" # a dissolved solid adds no volume to the estimate
    @test succeeded(c3) && qty(instructions(t3)[1]) ≈ 10u"mL" * 20u"g/L" / c1
    # the source and target conditions
    msg(; kw...) = diag_messages(first(run_steps([ST("d", "dilute_to_concentration"; source = "acid/A1", destination = "a/A1",
                                                    diluent = "water/A1", reagent = "stacid", concentration = "1 mol/L", volume = "50 mL", kw...)])))
    @test any(occursin("above the source concentration", m) for m in msg(concentration = "40 mol/L"))
    @test any(occursin("cannot read", m) for m in msg(concentration = "5 mL"))
    @test any(occursin("solid or liquid reagent", m) for m in msg(reagent = "STEcoli"))
    @test any(occursin("holds none of", m) for m in msg(reagent = "stwater", concentration = "50 percent"))
    @test any(occursin("needs a liquid reagent", m) for m in diag_messages(first(run_steps([ST("d", "dilute_to_concentration"; source = "acid/A1",
        destination = "a/A1", diluent = "water/A1", reagent = "stsalt", concentration = "10 percent", volume = "50 mL")]))))
    c4, _, _ = run_steps([ST("d", "dilute_to_concentration"; source = "a/A1", destination = "b/A1", diluent = "water/A1",
                             reagent = "stacid", concentration = "1 mol/L", volume = "50 mL")])
    @test anymsg(c4, "holds no volume")
    @test any(occursin("missing parameter \"concentration\"", m) for m in first(messages(ST("d", "dilute_to_concentration"; source = "acid/A1",
        destination = "a/A1", diluent = "water/A1", reagent = "stacid", volume = "50 mL"))))
end

@testset "serial_dilution" begin
    c, r, t = run_steps([ST("sd", "serial_dilution"; source = "acid/A1", diluent = "water/A1", destinations = ["t1/A1", "t2/A1", "t3/A1"],
                            factor = 2, volume = "1 mL")])
    @test succeeded(c)
    b = briefs(t)
    @test b == [(:transfer, "water/A1", "t1/A1", "1 mL"), (:transfer, "water/A1", "t2/A1", "1 mL"), (:transfer, "water/A1", "t3/A1", "1 mL"),
                (:transfer, "acid/A1", "t1/A1", "1 mL"), (:transfer, "t1/A1", "t2/A1", "1 mL"), (:transfer, "t2/A1", "t3/A1", "1 mL"),
                (:discard, "t3/A1", "1 mL")]
    frac(w) = Unitful.uconvert(Unitful.NoUnits, get(liquids(stock(w)), rgt"stacid", 0u"mL") / vol(w))
    @test frac(r["t1"][1, 1]) ≈ 1 / 2 && frac(r["t2"][1, 1]) ≈ 1 / 4 && frac(r["t3"][1, 1]) ≈ 1 / 8
    @test all(vol(r[k][1, 1]) ≈ 1u"mL" for k in ("t1", "t2", "t3"))
    # factor 10 with the last well kept
    c2, r2, t2 = run_steps([ST("sd", "serial_dilution"; source = "acid/A1", diluent = "water/A1", destinations = ["t1/A1", "t2/A1"],
                               factor = 10, volume = "0.5 mL", discard_last = false, aseptic = false)])
    @test succeeded(c2) && length(instructions(t2)) == 4 && qty(instructions(t2)[1]) ≈ 4.5u"mL"
    @test vol(r2["t2"][1, 1]) ≈ 5u"mL" && all(i -> i.args["aseptic"] === false, instructions(t2))
    mk(; kw...) = ST("sd", "serial_dilution"; merge(Dict(:source => "acid/A1", :diluent => "water/A1", :destinations => ["t1/A1"],
                                                      :factor => 2, :volume => "1 mL"), Dict(kw))...)
    @test any(occursin("greater than 1", m) for m in first(messages(mk(factor = 1))))
    @test any(occursin("must not be empty", m) for m in first(messages(mk(destinations = []))))
    @test any(occursin("destinations[2]", m) for m in first(messages(mk(destinations = ["t1/A1", "nowhere/A1"]))))
    @test any(occursin("must be a list", m) for m in first(messages(mk(destinations = "t1/A1"))))
    @test any(occursin("must be a number", m) for m in first(messages(mk(factor = "2"))))
end
