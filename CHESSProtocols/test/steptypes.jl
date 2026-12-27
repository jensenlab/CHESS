# Version 1 step types: valid, invalid and expansion tests for every type, then the golden protocols.

module StepTestLab
using CHESSCore, Unitful
import ..protocol_grid_labware
const stwater = add_reagent!("stwater"; phase = :liquid, display_name = "step water", molar_mass = 18.015u"g/mol", density = 1.00u"g/mL", pubchemid = 962)
const stsalt = add_reagent!("stsalt"; phase = :solid, display_name = "step salt", molar_mass = 58.44u"g/mol", density = 2.16u"g/mL", pubchemid = 5234)
const stbuffer = add_reagent!("stbuffer"; phase = :solid, display_name = "step buffer", molar_mass = 120.0u"g/mol", density = 1.5u"g/mL", pubchemid = 6000)
const stacid = add_reagent!("stacid"; phase = :liquid, display_name = "step acid", molar_mass = 36.46u"g/mol", density = 1.20u"g/mL", pubchemid = 313)
CHESSCore.register!(CHESSCore.Taxon("Escherichia_coli";scientific_name="Escherichia coli"))
CHESSCore.register!(CHESSCore.StrainEntry("STEcoli";taxon="Escherichia_coli",display_name="Escherichia coli K12"))
const Temperature = add_attribute_kind!(:Temperature, u"°C")
const Pressure = add_attribute_kind!(:Pressure, u"atm")
const LinearShaking = add_attribute_kind!(:LinearShaking, u"Hz")
const STTube = protocol_grid_labware("STTube", 1, 1, "50000 µL")
const STFlask = protocol_grid_labware("STFlask", 1, 1, "1000000 µL")
const STPlate = protocol_grid_labware("STPlate", 4, 6, "2000 µL"; interface = true)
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
        "plate" => build_location(SL.STPlate, "plate"), "bench" => build_location("bench"),
        "incubator" => build_location("incubator"), "centrifuge" => build_location("centrifuge"),
        "autoclave" => build_location("autoclave"), "freezer" => build_location("freezer"),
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
              "weigh_in", "bring_to_volume", "make_solution", "dilute_to_concentration", "serial_dilution", "titrate", "decant", "centrifuge",
              "wash", "lyophilize", "inoculate", "start_culture", "read_plate", "kinetic_read", "autoclave", "load_deck", "pourcast_run", "pourcast")
        @test n in names
        @test step_type_versions(n) == [1]
    end
    @test length(STEP_TYPES_V1) == 28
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

# a flask holding 10 mL of water with 1 g of salt dissolved in it
salty(r) = (deposit!(r["a"][1, 1], 10u"mL" * rgt"stwater"); deposit!(r["a"][1, 1], 1u"g" * rgt"stsalt"))

@testset "decant" begin
    c, r, t = run_steps([ST("dc", "decant"; vessel = "a/A1", residual = "1 mL")]; setup = salty)
    @test succeeded(c)
    i = only(instructions(t))
    @test i.kind === :discard && i.args["class"] === :solution && i.args["quantity"] ≈ 9u"mL"
    @test vol(r["a"][1, 1]) ≈ 1u"mL"
    # the liquid and what is dissolved in it go; the residual keeps its share of the solute
    @test 0u"g" < get(solids(stock(r["a"][1, 1])), rgt"stsalt", 0u"g") < 1u"g"
    # no residual removes all of the liquid; `into` moves it instead of discarding
    c2, r2, t2 = run_steps([ST("dc", "decant"; vessel = "a/A1", into = "waste/A1", aseptic = false)]; setup = salty)
    @test succeeded(c2)
    i2 = only(instructions(t2))
    @test i2.kind === :transfer && i2.args["destination"] == LocRef("waste", ["A1"]) && i2.args["quantity"] ≈ 10u"mL" && i2.args["aseptic"] === false
    @test vol(r2["waste"][1, 1]) ≈ 10u"mL" && vol(r2["a"][1, 1]) < 1u"mL"
    # invalid
    @test any(occursin("holds no liquid", m) for m in first(messages(ST("dc", "decant"; vessel = "b/A1"))))
    @test any(occursin("not more than the residual", m) for m in first(messages(ST("dc", "decant"; vessel = "a/A1", residual = "10 mL"); setup = salty)))
    @test any(occursin("missing parameter \"vessel\"", m) for m in first(messages(ST("dc", "decant"))))
    @test any(occursin("unknown parameter", m) for m in first(messages(ST("dc", "decant"; vessel = "a/A1", speed = 1))))
    @test any(occursin("must be a well", m) for m in first(messages(ST("dc", "decant"; vessel = "a"))))
    @test any(occursin("residual", m) for m in first(messages(ST("dc", "decant"; vessel = "a/A1", residual = "10 g"))))
end

@testset "centrifuge" begin
    c, r, t = run_steps([ST("cf", "centrifuge"; instrument = "centrifuge", speed = "4000 g", time = "10 minute")])
    @test succeeded(c)
    @test briefs(t) == [(:activate, "centrifuge"), (:deactivate, "centrifuge")]
    @test !is_active(r["centrifuge"])
    @test [x.path for x in trace(t)] == [["cf", "cf.1"], ["cf", "cf.3"]]
    @test any(occursin("missing parameter \"time\"", m) for m in first(messages(ST("cf", "centrifuge"; instrument = "centrifuge"))))
    @test any(occursin("missing parameter \"instrument\"", m) for m in first(messages(ST("cf", "centrifuge"; time = "1 minute"))))
    @test any(occursin("parameter \"time\"", m) for m in first(messages(ST("cf", "centrifuge"; instrument = "centrifuge", time = "5 g"))))
    @test any(occursin("unknown parameter", m) for m in first(messages(ST("cf", "centrifuge"; instrument = "centrifuge", time = "1 minute", rpm = 5))))
end

@testset "wash" begin
    pellet(r) = (deposit!(r["a"][1, 1], 10u"mL" * rgt"stwater"); deposit!(r["a"][1, 1], 1u"g" * rgt"stsalt"))
    c, r, t = run_steps([ST("w", "wash"; vessel = "a/A1", method = "centrifuge", medium = "water/A1", volume = "10 mL", cycles = 2,
                            residual = "1 mL", centrifuge = "centrifuge", time = "5 minute", waste = "waste/A1")]; setup = pellet)
    @test succeeded(c)
    @test [b[1] for b in briefs(t)] == [:activate, :deactivate, :transfer, :transfer, :activate, :deactivate, :transfer, :transfer]
    b = briefs(t)
    @test b[3][2:3] == ("a/A1", "waste/A1") && b[4][2:4] == ("water/A1", "a/A1", "10 mL")
    @test instructions(t)[3].args["class"] === :solution
    @test vol(r["a"][1, 1]) ≈ 11u"mL" && vol(r["waste"][1, 1]) > 17u"mL"
    @test trace(t)[3].path == ["w", "w.2", "w.2.1"]
    # a filter wash has no centrifuge and passes the liquid on
    c2, r2, t2 = run_steps([ST("w", "wash"; vessel = "a/A1", method = "filter", medium = "water/A1", volume = "5 mL", cycles = 1)]; setup = pellet)
    @test succeeded(c2) && [x.kind for x in instructions(t2)] == [:discard, :transfer]
    @test vol(r2["a"][1, 1]) ≈ 5u"mL"
    base = Dict(:vessel => "a/A1", :method => "centrifuge", :medium => "water/A1", :volume => "5 mL", :cycles => 1,
                :centrifuge => "centrifuge", :time => "1 minute")
    mk(; kw...) = ST("w", "wash"; merge(base, Dict(kw))...)
    @test any(occursin("must be \"centrifuge\" or \"filter\"", m) for m in first(messages(mk(method = "boil"); setup = pellet)))
    @test any(occursin("needs \"centrifuge\"", m) for m in first(messages(ST("w", "wash"; vessel = "a/A1", method = "centrifuge", medium = "water/A1", volume = "5 mL", cycles = 1, time = "1 minute"))))
    @test any(occursin("needs \"time\"", m) for m in first(messages(ST("w", "wash"; vessel = "a/A1", method = "centrifuge", medium = "water/A1", volume = "5 mL", cycles = 1, centrifuge = "centrifuge"))))
    @test any(occursin("at least 1", m) for m in first(messages(mk(cycles = 0))))
    @test any(occursin("parameter \"cycles\"", m) for m in first(messages(mk(cycles = "two"))))
    @test any(occursin("holds no liquid", m) for m in first(messages(mk())))
    @test any(occursin("unknown parameter", m) for m in first(messages(mk(shake = true))))
end

@testset "lyophilize" begin
    c, r, t = run_steps([ST("ly", "lyophilize"; vessel = "a/A1", instrument = "bench", time = "12 hr")]; setup = salty)
    @test succeeded(c)
    @test [x.kind for x in instructions(t)] == [:activate, :discard, :deactivate]
    @test instructions(t)[2].args["class"] === :liquid && instructions(t)[2].args["quantity"] ≈ 10u"mL"
    @test vol(r["a"][1, 1]) < 1u"mL" && get(solids(stock(r["a"][1, 1])), rgt"stsalt", 0u"g") ≈ 1u"g"
    # without an instrument the liquid is only removed
    c2, r2, t2 = run_steps([ST("ly", "lyophilize"; vessel = "a/A1")]; setup = salty)
    @test succeeded(c2) && [x.kind for x in instructions(t2)] == [:discard]
    @test any(occursin("holds no liquid", m) for m in first(messages(ST("ly", "lyophilize"; vessel = "b/A1"))))
    @test any(occursin("missing parameter \"vessel\"", m) for m in first(messages(ST("ly", "lyophilize"))))
    @test any(occursin("unknown parameter", m) for m in first(messages(ST("ly", "lyophilize"; vessel = "a/A1", temperature = "1 g"); setup = salty)))
    @test any(occursin("parameter \"time\"", m) for m in first(messages(ST("ly", "lyophilize"; vessel = "a/A1", time = "1 g"); setup = salty)))
end

@testset "inoculate" begin
    c, r, t = run_steps([ST("in", "inoculate"; source = "gstock/A1", destination = "a/A1", volume = "100 µL")])
    @test succeeded(c)
    i = only(instructions(t))
    @test i.kind === :transfer && i.args["aseptic"] === true && i.args["quantity"] == 100u"µL"
    @test vol(r["a"][1, 1]) ≈ 100u"µL"
    @test !iszero(get(organisms(stock(r["a"][1, 1])), org"STEcoli", 0u"OD*mL"))
    c2, _, t2 = run_steps([ST("in", "inoculate"; source = "gstock/A1", destination = "a/A1", volume = "100 µL", aseptic = false)])
    @test only(instructions(t2)).args["aseptic"] === false
    @test any(occursin("missing parameter \"volume\"", m) for m in first(messages(ST("in", "inoculate"; source = "gstock/A1", destination = "a/A1"))))
    @test any(occursin("missing parameter \"destination\"", m) for m in first(messages(ST("in", "inoculate"; source = "gstock/A1", volume = "1 µL"))))
    @test any(occursin("parameter \"volume\"", m) for m in first(messages(ST("in", "inoculate"; source = "gstock/A1", destination = "a/A1", volume = "1 g"))))
    @test any(occursin("negative quantity", m) for m in first(messages(ST("in", "inoculate"; source = "gstock/A1", destination = "a/A1", volume = "5 mL"))))
    @test any(occursin("unknown parameter", m) for m in first(messages(ST("in", "inoculate"; source = "gstock/A1", destination = "a/A1", volume = "1 µL", od = 1))))
end

@testset "start_culture" begin
    env = [Dict("attribute" => "Temperature", "value" => "37 °C")]
    c, r, t = run_steps([ST("sc", "start_culture"; stock = "gstock/A1", vessel = "a/A1", workspace = "bench", storage = "freezer",
                            incubator = "incubator", environment = env, duration = "8 hr")])
    @test succeeded(c)
    @test [x.kind for x in instructions(t)] == [:move, :transfer, :move, :set_attribute, :move]
    b = briefs(t)
    @test b[1] == (:move, "gstock", "bench") && b[2] == (:transfer, "gstock/A1", "a/A1", "1 μL") && b[3] == (:move, "gstock", "freezer")
    @test b[4] == (:set_attribute, "incubator", "Temperature", "37.0 °C") && b[5] == (:move, "a", "incubator")
    @test instructions(t)[2].args["aseptic"] === true
    @test parent(r["gstock"]) === r["freezer"] && parent(r["a"]) === r["incubator"]
    @test vol(r["a"][1, 1]) ≈ 1u"µL" && !iszero(get(organisms(stock(r["a"][1, 1])), org"STEcoli", 0u"OD*mL"))
    # the nominal volume is the default and can be overridden; the movements are optional
    c2, r2, t2 = run_steps([ST("sc", "start_culture"; stock = "gstock/A1", vessel = "a/A1", volume = "20 µL")])
    @test succeeded(c2) && [x.kind for x in instructions(t2)] == [:transfer] && vol(r2["a"][1, 1]) ≈ 20u"µL"
    mk(; kw...) = ST("sc", "start_culture"; merge(Dict(:stock => "gstock/A1", :vessel => "a/A1"), Dict(kw))...)
    @test any(occursin("need an \"incubator\"", m) for m in first(messages(mk(duration = "1 hr"))))
    @test any(occursin("need an \"incubator\"", m) for m in first(messages(mk(environment = env))))
    @test any(occursin("missing parameter \"stock\"", m) for m in first(messages(ST("sc", "start_culture"; vessel = "a/A1"))))
    @test any(occursin("environment[1].attribute", m) for m in first(messages(mk(incubator = "incubator", environment = [Dict("attribute" => "Wobble", "value" => "1 Hz")]))))
    @test any(occursin("does not match the unit of attribute", m) for m in first(messages(mk(incubator = "incubator", environment = [Dict("attribute" => "Temperature", "value" => "5 g")]))))
    @test any(occursin("environment[1]", m) for m in first(messages(mk(incubator = "incubator", environment = [Dict("attribute" => "Temperature")]))))
    @test any(occursin("unknown parameter", m) for m in first(messages(mk(shaker = 1))))
    @test any(occursin("parameter \"volume\"", m) for m in first(messages(mk(volume = "1 g"))))
end

@testset "read_plate" begin
    c, r, t = run_steps([ST("rp", "read_plate"; plate = "plate", read = "PAbsorbance", wells = ["A1", "B2"], instrument = "reader")])
    @test succeeded(c)
    @test briefs(t) == [(:plan_read, "plate/A1"), (:plan_read, "plate/B2")]
    @test [x.path for x in trace(t)] == [["rp", "rp.1"], ["rp", "rp.2"]]
    c2, _, t2 = run_steps([ST("rp", "read_plate"; plate = "plate", read = "PAbsorbance", unit = "percent")])
    @test succeeded(c2) && length(instructions(t2)) == 24 && instructions(t2)[1].args["unit"] == u"percent"
    @test any(occursin("unknown read kind", m) for m in first(messages(ST("rp", "read_plate"; plate = "plate", read = "pH"))))
    @test any(occursin("plate/Z9", m) || occursin("Z9", m) for m in first(messages(ST("rp", "read_plate"; plate = "plate", read = "PAbsorbance", wells = ["Z9"]))))
    @test any(occursin("must not be empty", m) for m in first(messages(ST("rp", "read_plate"; plate = "plate", read = "PAbsorbance", wells = []))))
    @test any(occursin("unknown unit", m) for m in first(messages(ST("rp", "read_plate"; plate = "plate", read = "PAbsorbance", unit = "blorps"))))
    @test any(occursin("cannot perform", m) for m in first(messages(ST("rp", "read_plate"; plate = "plate", read = "PAbsorbance", instrument = "bench"))))
    @test any(occursin("missing parameter \"read\"", m) for m in first(messages(ST("rp", "read_plate"; plate = "plate"))))
    @test any(occursin("wells[2]", m) for m in first(messages(ST("rp", "read_plate"; plate = "plate", read = "PAbsorbance", wells = ["A1", 7]))))
end

@testset "kinetic_read" begin
    env = [Dict("attribute" => "Temperature", "value" => "37 °C")]
    base = Dict(:plate => "plate", :read => "PAbsorbance", :interval => "30 minute", :count => 3, :reader => "reader", :wells => ["A1"])
    mk(; kw...) = ST("kr", "kinetic_read"; merge(base, Dict(kw))...)
    # robotic: the plate goes to the reader for each read and back to the incubator
    c, r, t = run_steps([mk(setup = "robotic", incubator = "incubator")])
    @test succeeded(c)
    @test [x.kind for x in instructions(t)] == repeat([:move, :plan_read, :move], 3)
    @test briefs(t)[1:3] == [(:move, "plate", "reader"), (:plan_read, "plate/A1"), (:move, "plate", "incubator")]
    @test parent(r["plate"]) === r["incubator"]
    # reader incubation: the environment is set once and the plate stays
    c2, r2, t2 = run_steps([mk(setup = "reader_incubation", environment = env)])
    @test succeeded(c2)
    @test [x.kind for x in instructions(t2)] == [:set_attribute, :move, :plan_read, :plan_read, :plan_read]
    @test briefs(t2)[1:2] == [(:set_attribute, "reader", "Temperature", "37.0 °C"), (:move, "plate", "reader")]
    @test parent(r2["plate"]) === r2["reader"]
    # the holds between reads are timing constraints and emit nothing
    @test count(x -> x.step.type == "hold", c2.steps[1].children) == 2
    # a full plate over many points
    c3, _, t3 = run_steps([mk(setup = "reader_incubation", count = 20, wells = nothing)])
    @test succeeded(c3) && count(x -> x.kind === :plan_read, instructions(t3)) == 20 * 24
    @test any(occursin("must be one of robotic, reader_incubation", m) for m in first(messages(mk(setup = "manual"))))
    @test any(occursin("needs \"incubator\"", m) for m in first(messages(mk(setup = "robotic"))))
    @test any(occursin("takes no \"environment\"", m) for m in first(messages(mk(setup = "robotic", incubator = "incubator", environment = env))))
    @test any(occursin("takes no \"incubator\"", m) for m in first(messages(mk(setup = "reader_incubation", incubator = "incubator"))))
    @test any(occursin("at least 1", m) for m in first(messages(mk(setup = "robotic", incubator = "incubator", count = 0))))
    @test any(occursin("must be positive", m) for m in first(messages(mk(setup = "robotic", incubator = "incubator", interval = "0 s"))))
    @test any(occursin("missing parameter \"setup\"", m) for m in first(messages(ST("kr", "kinetic_read"; plate = "plate", read = "PAbsorbance", interval = "1 minute", count = 1, reader = "reader"))))
    @test any(occursin("unknown read kind", m) for m in first(messages(mk(setup = "reader_incubation", read = "pH"))))
end

@testset "autoclave" begin
    c, r, t = run_steps([ST("ac", "autoclave"; vessel = "a/A1", autoclave = "autoclave", temperature = "121 °C", pressure = "1.2 atm",
                            time = "20 minute", return_to = "bench")]; setup = salty)
    @test succeeded(c)
    @test [x.kind for x in instructions(t)] == [:move, :set_attribute, :set_attribute, :activate, :deactivate, :move, :observe]
    b = briefs(t)
    @test b[1] == (:move, "a", "autoclave") && b[2] == (:set_attribute, "autoclave", "Temperature", "121.0 °C")
    @test b[3] == (:set_attribute, "autoclave", "Pressure", "1.2 atm") && b[6] == (:move, "a", "bench") && b[7] == (:observe, "a/A1", :sterile, true)
    @test is_sterile(r["a"][1, 1]) && parent(r["a"]) === r["bench"] && !is_active(r["autoclave"])
    @test c.stamp.step_types == ["activate@1", "autoclave@1", "hold@1", "move@1", "observe@1", "set_environment@1"]
    c2, r2, t2 = run_steps([ST("ac", "autoclave"; vessel = "a", autoclave = "autoclave", temperature = "121 °C", pressure = "1 atm", time = "15 minute")])
    @test succeeded(c2) && parent(r2["a"]) === r2["autoclave"] && last(briefs(t2)) == (:observe, "a", :sterile, true)
    mk(; kw...) = ST("ac", "autoclave"; merge(Dict(:vessel => "a/A1", :autoclave => "autoclave", :temperature => "121 °C", :pressure => "1 atm", :time => "1 minute"), Dict(kw))...)
    @test any(occursin("missing parameter \"time\"", m) for m in first(messages(ST("ac", "autoclave"; vessel = "a/A1", autoclave = "autoclave", temperature = "121 °C", pressure = "1 atm"))))
    @test any(occursin("does not match the unit", m) || occursin("Temperature", m) for m in first(messages(mk(temperature = "5 g"))))
    @test any(occursin("parameter \"time\"", m) for m in first(messages(mk(time = "5 g"))))
    @test any(occursin("unknown parameter", m) for m in first(messages(mk(cycles = 2))))
    @test !succeeded(first(run_steps([mk(autoclave = "nowhere")])))
end

@testset "load_deck" begin
    c, r, t = run_steps([ST("ld", "load_deck"; items = [Dict("child" => "a", "parent" => "incubator"), Dict("child" => "b", "parent" => "bench", "lock" => true)])])
    @test succeeded(c)
    @test briefs(t) == [(:move, "a", "incubator"), (:move, "b", "bench")]
    @test instructions(t)[2].args["lock"] === true
    @test parent(r["a"]) === r["incubator"] && parent(r["b"]) === r["bench"]
    @test [x.path for x in trace(t)] == [["ld", "ld.1"], ["ld", "ld.2"]]
    @test any(occursin("must not be empty", m) for m in first(messages(ST("ld", "load_deck"; items = []))))
    @test any(occursin("missing parameter \"items\"", m) for m in first(messages(ST("ld", "load_deck"))))
    @test any(occursin("items[1].parent", m) for m in first(messages(ST("ld", "load_deck"; items = [Dict("child" => "a")]))))
    @test any(occursin("items[2].child", m) for m in first(messages(ST("ld", "load_deck"; items = [Dict("child" => "a", "parent" => "bench"), Dict("child" => "nowhere", "parent" => "bench")]))))
    @test any(occursin("unknown parameter", m) for m in first(messages(ST("ld", "load_deck"; items = [Dict("child" => "a", "parent" => "bench")], speed = 1))))
end

@testset "pourcast" begin
    c, r, t = run_steps([ST("pc", "pourcast"; name = "cast 1", handler = "reader", program = "plate fill",
                            loading = [Dict("child" => "a", "parent" => "bench", "return_to" => "incubator")],
                            transfers = [Dict("source" => "water/A1", "destination" => "a/A1", "quantity" => "10 mL", "configuration" => "tip8"),
                                         Dict("source" => "salt/A1", "destination" => "a/A1", "quantity" => "1 g", "aseptic" => false)])])
    @test [d.message for d in c.diagnostics] == String[]
    # load, the transfers of the run, unload
    @test briefs(t) == [(:move, "a", "bench"), (:transfer, "water/A1", "a/A1", "10 mL"), (:transfer, "salt/A1", "a/A1", "1 g"), (:move, "a", "incubator")]
    @test instructions(t)[2].args["configuration"] == "tip8" && instructions(t)[3].args["aseptic"] === false
    @test vol(r["a"][1, 1]) ≈ 10u"mL" && parent(r["a"]) === r["incubator"]
    # the three tasks are the children of the step; the transfers sit under the run
    @test [x.path for x in trace(t)] == [["pc", "pc.1", "pc.1.1"], ["pc", "pc.2", "pc.2.1"], ["pc", "pc.2", "pc.2.2"], ["pc", "pc.3", "pc.3.1"]]
    # without return_to the labware stays on the deck; loading is optional
    _, r2, t2 = run_steps([ST("pc", "pourcast"; loading = [Dict("child" => "a", "parent" => "bench")],
                              transfers = [Dict("source" => "water/A1", "destination" => "a/A1", "quantity" => "1 mL")])])
    @test length(instructions(t2)) == 2 && parent(r2["a"]) === r2["bench"]
    c3, _, t3 = run_steps([ST("pc", "pourcast"; transfers = [Dict("source" => "water/A1", "destination" => "a/A1", "quantity" => "1 mL")])])
    @test succeeded(c3) && length(instructions(t3)) == 1
    tr(; kw...) = merge(Dict("source" => "water/A1", "destination" => "a/A1", "quantity" => "1 mL"), Dict(String(k) => v for (k, v) in kw))
    @test any(occursin("exactly one of \"cast\" and \"transfers\"", m) for m in first(messages(ST("pc", "pourcast"))))
    @test any(occursin("transfers[1].quantity", m) for m in first(messages(ST("pc", "pourcast"; transfers = [tr(quantity = "1 K")]))))
    @test any(occursin("transfers[2].destination", m) for m in first(messages(ST("pc", "pourcast"; transfers = [tr(), Dict("source" => "water/A1", "quantity" => "1 mL")]))))
    @test any(occursin("class", m) for m in first(messages(ST("pc", "pourcast"; transfers = [tr(class = "gas")]))))
    @test any(occursin("loading[1].child", m) for m in first(messages(ST("pc", "pourcast"; loading = [Dict("parent" => "bench")], transfers = [tr()]))))
    @test any(occursin("loading[1].return_to", m) for m in first(messages(ST("pc", "pourcast"; loading = [Dict("child" => "a", "parent" => "bench", "return_to" => "nowhere")], transfers = [tr()]))))
    @test any(occursin("unknown parameter", m) for m in first(messages(ST("pc", "pourcast"; transfers = [tr()], solver = "x"))))
    @test any(occursin("negative quantity", m) for m in first(messages(ST("pc", "pourcast"; transfers = [tr(quantity = "5 L")]))))
end

# ---- golden protocols ----

# An instruction listing equals the expected one; quantities (given as Unitful values) compare approximately.
function golden_ok(t, expected)
    b = briefs(t)
    length(b) == length(expected) || return false
    for (x, e) in zip(b, expected)
        length(x) == length(e) || return false
        for (u, v) in zip(x, e)
            if v isa Unitful.Quantity
                (u isa String && isapprox(parse_quantity(u), v)) || return false
            else
                u == v || return false
            end
        end
    end
    return true
end

@testset "golden: titration" begin
    # one medium weighed into water and brought to volume, titrated with an acid; the increments are given as cumulative
    # volumes and the titrate step turns them into the amount added each time
    steps = Step[ST("medium", "make_solution"; vessel = "a/A1", solutes = [Dict("source" => "salt/A1", "mass" => "2 g")],
                    diluent = "water/A1", volume = "100 mL", initial_volume = "90 mL"),
                 ST("cal", "manual_mark"; text = "calibrate the pH probe in the pH 4, 7 and 10 buffers"),
                 ST("titr", "titrate"; vessel = "a/A1", titrant = "acid/A1", cumulative = ["0.5 mL", "1 mL", "2 mL"],
                    read = "PAbsorbance", instrument = "reader")]
    c, r, t = run_steps(steps)
    @test succeeded(c)
    @test golden_ok(t, [
        (:transfer, "water/A1", "a/A1", 90u"mL"), (:transfer, "salt/A1", "a/A1", 2u"g"), (:transfer, "water/A1", "a/A1", 10u"mL"),
        (:plan_read, "a/A1"),
        (:transfer, "acid/A1", "a/A1", 0.5u"mL"), (:plan_read, "a/A1"),
        (:transfer, "acid/A1", "a/A1", 0.5u"mL"), (:plan_read, "a/A1"),
        (:transfer, "acid/A1", "a/A1", 1.0u"mL"), (:plan_read, "a/A1"),
    ])
    @test vol(r["a"][1, 1]) ≈ 102u"mL"
    @test [x.step_id for x in trace(t)] == [fill("medium", 3); fill("titr", 7)]
    @test c.stamp.step_types == ["bring_to_volume@1", "make_solution@1", "manual_mark@1", "plan_read@1", "titrate@1", "transfer@1", "weigh_in@1"]
    @test only(s for s in c.steps if s.step.id == "cal").children == [] # a manual mark compiles to nothing
end

@testset "golden: neutralization" begin
    steps = Step[
        # source tubes by weigh-and-fill
        ST("src1", "make_solution"; vessel = "t1/A1", solutes = [Dict("source" => "salt/A1", "mass" => "2 g")], diluent = "water/A1", volume = "50 mL"),
        ST("src2", "make_solution"; vessel = "t2/A1", solutes = [Dict("source" => "buffer/A1", "mass" => "3 g")], diluent = "water/A1", volume = "50 mL"),
        # titrant diluted from the concentrated acid
        ST("titrant", "dilute_to_concentration"; source = "acid/A1", destination = "t3/A1", diluent = "water/A1",
           reagent = "stacid", concentration = "1 mol/L", volume = "50 mL"),
        ST("check", "manual_mark"; text = "the deck must match the diagram"),
        ST("deck", "load_deck"; items = [Dict("child" => k, "parent" => "bench") for k in ("plate", "t1", "t2", "t3")]),
        ST("cast", "pourcast"; name = "neutralization", handler = "reader",
           transfers = [Dict("source" => "t1/A1", "destination" => "plate/A1", "quantity" => "1 mL"),
                        Dict("source" => "t2/A1", "destination" => "plate/A2", "quantity" => "1 mL"),
                        Dict("source" => "t3/A1", "destination" => "plate/B1", "quantity" => "1 mL"),
                        Dict("source" => "t3/A1", "destination" => "plate/B2", "quantity" => "1 mL")]),
        ST("ph", "read_plate"; plate = "plate", read = "PAbsorbance", wells = ["A1", "A2", "B1", "B2"], instrument = "reader"),
    ]
    c, r, t = run_steps(steps)
    @test succeeded(c)
    v1 = 50u"mL" * 1u"mol/L" * 36.46u"g/mol" / 1.2u"g/mL"
    @test golden_ok(t, [
        (:transfer, "salt/A1", "t1/A1", 2u"g"), (:transfer, "water/A1", "t1/A1", 50u"mL" - 2u"g" / 2.16u"g/mL"),
        (:transfer, "buffer/A1", "t2/A1", 3u"g"), (:transfer, "water/A1", "t2/A1", 50u"mL" - 3u"g" / 1.5u"g/mL"),
        (:transfer, "acid/A1", "t3/A1", v1), (:transfer, "water/A1", "t3/A1", 50u"mL" - v1),
        (:move, "plate", "bench"), (:move, "t1", "bench"), (:move, "t2", "bench"), (:move, "t3", "bench"),
        (:transfer, "t1/A1", "plate/A1", 1u"mL"), (:transfer, "t2/A1", "plate/A2", 1u"mL"),
        (:transfer, "t3/A1", "plate/B1", 1u"mL"), (:transfer, "t3/A1", "plate/B2", 1u"mL"),
        (:plan_read, "plate/A1"), (:plan_read, "plate/A2"), (:plan_read, "plate/B1"), (:plan_read, "plate/B2"),
    ])
    @test all(vol(r["plate"][i, j]) ≈ 1u"mL" for (i, j) in ((1, 1), (1, 2), (2, 1), (2, 2)))
    @test vol(r["t3"][1, 1]) ≈ 48u"mL" && parent(r["t1"]) === r["bench"]
    @test unique(x.step_id for x in trace(t)) == ["src1", "src2", "titrant", "deck", "cast", "ph"]
    @test c.stamp.step_types == ["bring_to_volume@1", "dilute_to_concentration@1", "load_deck@1", "make_solution@1", "manual_mark@1",
                                 "move@1", "plan_read@1", "pourcast@1", "pourcast_run@1", "read_plate@1", "transfer@1", "weigh_in@1"]
    # a protocol written for another amount compiles to different instructions from the same steps
    c2, _, t2 = run_steps(steps[1:1]; setup = r -> deposit!(r["t1"][1, 1], 5u"mL" * rgt"stwater"))
    @test succeeded(c2) && qty(instructions(t2)[2]) ≈ 45u"mL"
end

@testset "golden: growth stages compile in order" begin
    P(name, steps) = Protocol(name, steps; roles = ROLE_NAMES)
    stage1 = [ST("medium", "transfer"; source = "water/A1", destination = "culture/A1", quantity = "5 mL"),
              ST("overnight", "start_culture"; stock = "gstock/A1", vessel = "culture/A1", workspace = "bench", storage = "freezer",
                 incubator = "incubator", environment = [Dict("attribute" => "Temperature", "value" => "37 °C")], duration = "16 hr")]
    stage2 = [ST("wash", "wash"; vessel = "culture/A1", method = "centrifuge", medium = "water/A1", volume = "5 mL", cycles = 2,
                 residual = "0.5 mL", centrifuge = "centrifuge", time = "5 minute", waste = "waste/A1")]
    stage3 = [ST("media", "pourcast"; name = "growth media", handler = "reader", loading = [Dict("child" => "plate", "parent" => "bench")],
                 transfers = [Dict("source" => "water/A1", "destination" => "plate/$w", "quantity" => "1 mL") for w in ("A1", "A2", "A3")])]
    stage4 = [ST("inoc$k", "inoculate"; source = "culture/A1", destination = "plate/A$k", volume = "100 µL") for k in 1:3]
    stage5 = [ST("growth", "kinetic_read"; plate = "plate", read = "PAbsorbance", interval = "30 minute", count = 3, setup = "robotic",
                 reader = "reader", incubator = "incubator", wells = ["A1", "A2", "A3"])]
    stages = [("overnight culture", stage1), ("culture preparation", stage2), ("media preparation", stage3),
              ("inoculation", stage4), ("incubation and monitoring", stage5)]

    roles = step_roles()
    compiled = []
    for (name, steps) in stages
        target = MemoryTarget(roles)
        c = compile(P(name, steps), target)
        @test succeeded(c)
        push!(compiled, (c, target))
    end
    counts = [length(instructions(t)) for (_, t) in compiled]
    @test counts == [6, 8, 4, 3, 15]
    # each stage starts from what the earlier ones planned
    @test [x.kind for x in instructions(compiled[1][2])] == [:transfer, :move, :transfer, :move, :set_attribute, :move]
    @test parent(roles["gstock"]) === roles["freezer"] && vol(roles["waste"][1, 1]) > 8u"mL"
    # 5 mL medium, two washes each leaving 0.5 mL and refilling 5 mL, then three 100 µL inocula
    @test isapprox(vol(roles["culture"][1, 1]), 5.2u"mL"; rtol = 1e-2)
    @test all(!iszero(get(organisms(stock(roles["plate"][1, k])), org"STEcoli", 0u"OD*mL")) for k in 1:3)
    @test parent(roles["plate"]) === roles["incubator"]
    @test all(!isempty(c.stamp.step_types) for (c, _) in compiled)
    # the stages depend on one another: the same stages out of order do not compile
    fresh = step_roles()
    bad = compile(P("inoculation", stage4), MemoryTarget(fresh))
    @test !succeeded(bad) && any(occursin("from an empty well", d.message) for d in bad.diagnostics)
    washless = compile(P("culture preparation", stage2), MemoryTarget(step_roles()))
    @test !succeeded(washless) && any(occursin("holds no liquid", d.message) for d in washless.diagnostics)
end

@testset "titrate" begin
    c, r, t = run_steps([ST("ti", "titrate"; vessel = "a/A1", titrant = "acid/A1", cumulative = ["1 mL", "1.5 mL", "4 mL"],
                            read = "PAbsorbance", unit = "percent", instrument = "reader")]; setup = r -> deposit!(r["a"][1, 1], 10u"mL" * rgt"stwater"))
    @test succeeded(c)
    @test golden_ok(t, [(:plan_read, "a/A1"), (:transfer, "acid/A1", "a/A1", 1u"mL"), (:plan_read, "a/A1"),
                        (:transfer, "acid/A1", "a/A1", 0.5u"mL"), (:plan_read, "a/A1"),
                        (:transfer, "acid/A1", "a/A1", 2.5u"mL"), (:plan_read, "a/A1")])
    @test vol(r["a"][1, 1]) ≈ 14u"mL" && instructions(t)[1].args["unit"] == u"percent"
    @test [x.path for x in trace(t)][2] == ["ti", "ti.2"]
    # without reads, or without the initial read
    c2, _, t2 = run_steps([ST("ti", "titrate"; vessel = "a/A1", titrant = "acid/A1", cumulative = ["1 mL", "2 mL"])])
    @test succeeded(c2) && [x.kind for x in instructions(t2)] == [:transfer, :transfer]
    c3, _, t3 = run_steps([ST("ti", "titrate"; vessel = "a/A1", titrant = "acid/A1", cumulative = ["1 mL"], read = "PAbsorbance", read_initial = false)])
    @test succeeded(c3) && [x.kind for x in instructions(t3)] == [:transfer, :plan_read]
    mk(; kw...) = ST("ti", "titrate"; merge(Dict(:vessel => "a/A1", :titrant => "acid/A1", :cumulative => ["1 mL", "2 mL"]), Dict(kw))...)
    @test any(occursin("not above the previous volume", m) for m in first(messages(mk(cumulative = ["2 mL", "1 mL"]))))
    @test any(occursin("not above the previous volume", m) for m in first(messages(mk(cumulative = ["1 mL", "1 mL"]))))
    @test any(occursin("must be positive", m) for m in first(messages(mk(cumulative = ["0 mL"]))))
    @test any(occursin("must not be empty", m) for m in first(messages(mk(cumulative = []))))
    @test any(occursin("cumulative[2]", m) for m in first(messages(mk(cumulative = ["1 mL", "2 g"]))))
    @test any(occursin("need a \"read\"", m) for m in first(messages(mk(instrument = "reader"))))
    @test any(occursin("unknown read kind", m) for m in first(messages(mk(read = "pH"))))
    @test any(occursin("missing parameter \"titrant\"", m) for m in first(messages(ST("ti", "titrate"; vessel = "a/A1", cumulative = ["1 mL"]))))
    @test any(occursin("must be a well", m) for m in first(messages(mk(vessel = "a"))))
    @test any(occursin("unknown parameter", m) for m in first(messages(mk(rate = 1))))
end

# An in-memory scheduling result: any type with a `pourcast_transfers` method can be registered by name.
struct FakeCast
    moves::Vector{Any}
end
CHESSProtocols.pourcast_transfers(c::FakeCast) = [(source = LocRef(s[1], [s[2]]), destination = LocRef(d[1], [d[2]]), quantity = q) for (s, d, q) in c.moves]

@testset "pourcast from an in-memory object" begin
    clear_pourcasts!()
    register_pourcast!("cast 1", FakeCast([(("water", "A1"), ("a", "A1"), 10u"mL"), (("salt", "A1"), ("a", "A1"), 1.0u"g")]))
    c, r, t = run_steps([ST("pc", "pourcast"; cast = "cast 1", loading = [Dict("child" => "a", "parent" => "bench")], handler = "reader")])
    @test succeeded(c)
    @test golden_ok(t, [(:move, "a", "bench"), (:transfer, "water/A1", "a/A1", 10u"mL"), (:transfer, "salt/A1", "a/A1", 1u"g")])
    @test instructions(t)[2].args["instrument"] == LocRef("reader") && vol(r["a"][1, 1]) ≈ 10u"mL"
    @test [x.path for x in trace(t)][3] == ["pc", "pc.2", "pc.2.2"]
    # the registered object can be replaced; an unregistered name, a type without a method, and both sources are errors
    register_pourcast!("cast 1", FakeCast([(("water", "A1"), ("b", "A1"), 2u"mL")]))
    c2, r2, t2 = run_steps([ST("pc", "pourcast"; cast = "cast 1")])
    @test succeeded(c2) && vol(r2["b"][1, 1]) ≈ 2u"mL"
    @test any(occursin("no pourcast named \"nope\"", m) for m in first(messages(ST("pc", "pourcast"; cast = "nope"))))
    register_pourcast!("odd", 3)
    @test any(occursin("no transfers can be read from a Int64", m) for m in first(messages(ST("pc", "pourcast"; cast = "odd"))))
    register_pourcast!("empty", FakeCast([]))
    @test any(occursin("has no transfers", m) for m in first(messages(ST("pc", "pourcast"; cast = "empty"))))
    @test any(occursin("exactly one of", m) for m in first(messages(ST("pc", "pourcast"; cast = "cast 1", transfers = [Dict("source" => "water/A1", "destination" => "a/A1", "quantity" => "1 mL")]))))
    register_pourcast!("elsewhere", FakeCast([(("nowhere", "A1"), ("a", "A1"), 1u"mL")]))
    @test !succeeded(first(run_steps([ST("pc", "pourcast"; cast = "elsewhere")])))
    clear_pourcasts!()
    @test isempty(CHESSProtocols.POURCASTS)
end
