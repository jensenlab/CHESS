# Document rendering: golden documents for the titration, neutralization and growth-stage protocols, a step of every
# type, the generic rendering, progress and the header.

include("render_protocols.jl")

const GOLDEN_DIR = joinpath(@__DIR__, "golden")

# Compare a document with its golden file; RENDER_UPDATE=1 rewrites the files.
function golden_matches(name, ext, doc)
    path = joinpath(GOLDEN_DIR, string(name, ".", ext))
    if get(ENV, "RENDER_UPDATE", "") == "1"
        mkpath(GOLDEN_DIR)
        write(path, doc)
    end
    return isfile(path) && read(path, String) == doc
end
slug(p) = replace(p.name, " " => "_")

@testset "render: golden documents" begin
    for p in Any[titration_protocol(), neutralization_protocol(), growth_stage_protocols()...]
        @test golden_matches(slug(p), "md", render_protocol(p))
        @test golden_matches(slug(p), "txt", render_protocol(p; format = :text))
    end
end

@testset "render: header" begin
    p = growth_stage_protocols()[3]
    md = render_protocol(p)
    @test startswith(md, "# media preparation (revision 1)\n")
    @test occursin("**After:** culture preparation\n", md)
    @test occursin("- `plate`\n", md) && occursin("## Steps", md)
    txt = render_protocol(p; format = :text)
    @test occursin("After: culture preparation\n", txt) && !occursin("**", txt) && !occursin('`', txt)
    # no after, no description: neither line appears
    q = growth_stage_protocols()[1]
    @test !occursin("After", render_protocol(q))
    @test occursin("deionized water", render_protocol(titration_protocol()))
    @test occursin("Titrate a medium with acid", render_protocol(titration_protocol()))
    @test_throws ArgumentError render_protocol(p; format = :html)
end

# One step of every kind, rendered as text.
function all_types_protocol()
    Protocol("all", Step[
        ST("tr", "transfer"; source = "water/A1", destination = "a/A1", quantity = "5 mL", class = "liquid", aseptic = true, configuration = "manual", instrument = "reader"),
        ST("di", "discard"; source = "a/A1", quantity = "1 mL"),
        ST("mv", "move"; child = "a", parent = "bench", lock = true),
        ST("se", "set_environment"; location = "incubator", attribute = "Temperature", value = "37 °C"),
        ST("ac", "activate"; location = "centrifuge"),
        ST("ac2", "activate"; location = "centrifuge", active = false),
        ST("lk", "lock"; location = "a"),
        ST("lk2", "lock"; location = "a", locked = false),
        ST("ob", "observe"; location = "a/A1", facet = "sterile", value = false),
        ST("ob2", "observe"; location = "a/A1", component = "stwater", quantity = "2 mL"),
        ST("pr", "plan_read"; location = "plate/A1", read = "PAbsorbance", unit = "percent"),
        ST("ho", "hold"; after = "tr", before = "mv", min = "1 minute", max = "2 minute"),
        ST("ho2", "hold"; after = "tr", max = "1 hr"),
        ST("ma", "manual_mark"; text = "check the label"),
        ST("wi", "weigh_in"; source = "salt/A1", destination = "a/A1", mass = "1 g"),
        ST("bv", "bring_to_volume"; destination = "a/A1", diluent = "water/A1", volume = "10 mL"),
        ST("sd", "serial_dilution"; source = "a/A1", diluent = "water/A1", destinations = ["plate/A1", "plate/A2"], factor = 2, volume = "1 mL"),
        ST("de", "decant"; vessel = "culture/A1", residual = "0.5 mL", into = "waste/A1"),
        ST("de2", "decant"; vessel = "culture/A1"),
        ST("ce", "centrifuge"; instrument = "centrifuge", speed = "4000 g", time = "5 minute"),
        ST("ly", "lyophilize"; vessel = "culture/A1", instrument = "freezer", time = "8 hr"),
        ST("au", "autoclave"; vessel = "a", autoclave = "autoclave", temperature = "121 °C", pressure = "2 atm", time = "20 minute", return_to = "bench"),
        ST("kr", "kinetic_read"; plate = "plate", read = "PAbsorbance", interval = "10 minute", count = 1, setup = "reader_incubation", reader = "reader",
           environment = [Dict("attribute" => "Temperature", "value" => "30 °C")]),
        ST("pc", "pourcast"; cast = "scheduled", loading = [Dict("child" => "plate", "parent" => "bench", "lock" => true)]),
    ]; roles = ROLE_NAMES)
end

@testset "render: every step type has a template" begin
    @test all(has_render_template, STEP_TYPES_V1)
    @test length(STEP_TYPES_V1) == 28
    p = all_types_protocol()
    @test isempty(validate_protocol(p))
    out = render_protocol(p; format = :text, strict = true)
    @test !occursin("invalid", out) && !occursin("(version", out)
    for expected in [
            "Transfer 5 mL liquid from water/A1 to a/A1 (manual). Aseptically. on reader",
            "Discard 1 mL from a/A1.", "Move a to bench and lock it.", "Set Temperature of incubator to 37 °C.",
            "Switch on centrifuge.", "Switch off centrifuge.", "Lock a.", "Unlock a.",
            "Record that a/A1 is not sterile.", "Record 2 mL of step water in a/A1.", "Read PAbsorbance in percent in plate/A1.",
            "Allow between 1 minute and 2 minute between step 1 (tr) and step 3 (mv).", "Allow at most 1 hr after step 1 (tr).",
            "check the label", "Weigh 1 g of salt/A1 into a/A1.", "Bring a/A1 to 10 mL with water/A1.",
            "Make a 2-fold serial dilution of a/A1 over 2 wells, 1 mL per well, using water/A1 as diluent; discard 1 mL from the last well.",
            "Wells, in order: plate/A1, plate/A2", "Remove the liquid from culture/A1, leaving 0.5 mL into waste/A1.",
            "Remove the liquid from culture/A1 and discard it.", "Centrifuge in centrifuge at 4000 g for 5 minute.",
            "Lyophilize culture/A1 in freezer for 8 hr.", "Autoclave a in autoclave at 121 °C and 2 atm for 20 minute, then move it to bench.",
            "Read PAbsorbance on plate 1 time, every 10 minute, with reader.", "Set Temperature of reader to 30 °C.",
            "Run the pourcast:", "Run: perform the transfers of the scheduling result scheduled.", "Load: Move plate to bench and lock it."]
        @test occursin(expected, out)
    end
end

@testset "render: generic rendering and invalid steps" begin
    register_step_type!(FunctionStepType("render_plain", 1))
    p = Protocol("g", Step[ST("a", "render_plain"; zeta = 1, alpha = "x"), ST("b", "no_such_type"; k = [1, 2]),
                           ST("c", "transfer"; source = "water/A1"), ST("d", "render_plain")]; roles = ROLE_NAMES)
    out = render_protocol(p; format = :text)
    @test occursin("1. [a] render_plain (version 1): alpha = \"x\", zeta = 1.", out)
    @test occursin("2. [b] no_such_type (version 1): k = [1,2]. [invalid: ", out) && occursin("not registered", out)
    @test occursin("3. [c] transfer (version 1): source = \"water/A1\". [invalid: ", out) && occursin("missing parameter", out)
    @test occursin("4. [d] render_plain (version 1).", out)
    @test occursin("alpha = `\"x\"`", render_protocol(p))
    @test !has_render_template(get_step_type("render_plain", 1))
    @test_throws StepError render_protocol(Protocol("g", [ST("a", "render_plain")]; roles = ROLE_NAMES); strict = true)
    @test render_protocol(Protocol("g", [ST("a", "render_plain")]; roles = ROLE_NAMES)) isa String
end

# A step type that is not a FunctionStepType defines render_step by dispatch.
struct RenderedByMethod <: StepType end
CHESSProtocols.step_type_name(::RenderedByMethod) = "render_method"
CHESSProtocols.step_type_version(::RenderedByMethod) = 1
CHESSProtocols.render_step(::RenderedByMethod, step::Step, parsed, rc::RenderContext) =
    RenderedStep("Do the thing " * render_code(rc, step.id) * ".", ["first", "second"])
struct NoRender <: StepType end
CHESSProtocols.step_type_name(::NoRender) = "render_none"
CHESSProtocols.step_type_version(::NoRender) = 1

@testset "render: the template hook" begin
    register_step_type!(RenderedByMethod())
    register_step_type!(NoRender())
    register_step_type!(FunctionStepType("render_fn", 1; render = (step, x, rc) -> RenderedStep("Function " * step.id)))
    @test has_render_template(RenderedByMethod()) && !has_render_template(NoRender())
    @test has_render_template(get_step_type("render_fn", 1))
    p = Protocol("h", Step[ST("m", "render_method"), ST("f", "render_fn"), ST("n", "render_none")]; roles = ROLE_NAMES)
    out = render_protocol(p; format = :text)
    @test occursin("1. [m] Do the thing m.\n   - first\n   - second\n", out)
    @test occursin("2. [f] Function f\n", out) && occursin("3. [n] render_none (version 1).", out)
    @test occursin("Do the thing `m`.", render_protocol(p))
    @test_throws StepError render_protocol(p; strict = true)
    # a template receives the parsed parameters
    register_step_type!(FunctionStepType("render_parsed", 1; parse = (step, ctx) -> parse_quantity(step.params["q"]),
                                         render = (step, x, rc) -> RenderedStep(render_quantity(rc, 2x))))
    @test occursin("[q] 10 mL", render_protocol(Protocol("h", [ST("q", "render_parsed"; q = "5 mL")]; roles = ROLE_NAMES); format = :text))
end

@testset "render: progress is optional and supplied by the caller" begin
    p = titration_protocol()
    plain = render_protocol(p; format = :text)
    @test !occursin("not started", plain) && !occursin(" done", plain)
    prog = [StepProgress("medium", 1, 3, 3, false, :done), StepProgress("cal", 2, 0, 0, true, :done),
            StepProgress("titr", 3, 7, 2, false, :partial), StepProgress("settle", 4, 0, 0, false, :not_started)]
    out = render_protocol(p; format = :text, progress = prog)
    @test occursin("[medium] Make 100 mL of solution in a/A1. (done)", out)
    @test occursin("[cal] calibrate the pH probe in the pH 4, 7 and 10 buffers (done (marked))", out)
    @test occursin("[titr] Titrate a/A1 with acid/A1. (2 of 7 done)", out)
    @test occursin("(not started)", out)
    # a dictionary by step ID works too, and steps without an entry show no state
    out2 = render_protocol(p; format = :markdown, progress = Dict("titr" => prog[3]))
    @test occursin("(2 of 7 done)", out2) && !occursin("(done)", out2)
    @test replace(out, r" \((done|done \(marked\)|\d+ of \d+ done|not started)\)$"m => "") == plain
end

@testset "render: stages in a directory" begin
    stages = growth_stage_protocols()
    docs = [render_protocol(p; format = :text) for p in stage_order(reverse(stages))]
    @test [match(r"^(.*) \(revision", d)[1] for d in docs] == [p.name for p in stages]
    @test all(i -> occursin("After: " * stages[i-1].name, docs[i]), 2:5)
end

@testset "render: deck image of a pourcast" begin
    p = Protocol("deck", [ST("pc", "pourcast"; name = "fill", handler = "reader", program = "plate fill",
                             loading = [Dict("child" => "plate", "parent" => "bench", "return_to" => "incubator", "lock" => true),
                                        Dict("child" => "a", "parent" => "bench")],
                             transfers = [Dict("source" => "water/A1", "destination" => "plate/A1", "quantity" => "1 mL")])]; roles = ROLE_NAMES)
    mktempdir() do dir
        md = render_protocol(p; image_dir = dir)
        @test occursin("![Deck layout of reader](deck-pc-deck.svg)", md)
        svg = read(joinpath(dir, "deck-pc-deck.svg"), String)
        @test occursin("<svg", svg) && occursin(">bench<", svg) && occursin("plate (locked)", svg) && occursin(">a<", svg)
        @test occursin("Unload: Move `plate` to `incubator`.", md)
        @test !occursin("![", render_protocol(p))
        @test_throws ArgumentError render_protocol(p; format = :text, image_dir = dir)
    end
    # a layout for the handler draws the deck with each labware in its slot
    layout = CHESSProtocols.CHESSRendering.SlotLayout("reader deck", 300, 110,
        [CHESSProtocols.CHESSRendering.sbs_slot("left", 75, 55), CHESSProtocols.CHESSRendering.sbs_slot("right", 225, 55)])
    q = Protocol("deck", [ST("pc", "pourcast"; handler = "reader",
                             loading = [Dict("child" => "plate", "parent" => "bench", "slot" => "left"),
                                        Dict("child" => "a", "parent" => "bench", "slot" => "right")],
                             transfers = [Dict("source" => "water/A1", "destination" => "plate/A1", "quantity" => "1 mL")])]; roles = ROLE_NAMES)
    mktempdir() do dir
        render_protocol(q; image_dir = dir, layouts = Dict("reader" => layout))
        svg = read(joinpath(dir, "deck-pc-deck.svg"), String)
        @test occursin(">left<", svg) && occursin(">right<", svg) && occursin(">plate<", svg)
        bad = Protocol("deck", [ST("pc", "pourcast"; handler = "reader",
                                   loading = [Dict("child" => "plate", "parent" => "bench", "slot" => "middle")],
                                   transfers = [Dict("source" => "water/A1", "destination" => "plate/A1", "quantity" => "1 mL")])]; roles = ROLE_NAMES)
        @test_throws ArgumentError render_protocol(bad; image_dir = dir, layouts = Dict("reader" => layout))
    end
end
