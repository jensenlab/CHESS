# The golden protocols of the step type tests, as protocols with a header, for the rendering tests.

function titration_protocol()
    Protocol("titration", Step[
        ST("medium", "make_solution"; vessel = "a/A1", solutes = [Dict("source" => "salt/A1", "mass" => "2 g")],
           diluent = "water/A1", volume = "100 mL", initial_volume = "90 mL"),
        ST("cal", "manual_mark"; text = "calibrate the pH probe in the pH 4, 7 and 10 buffers"),
        ST("titr", "titrate"; vessel = "a/A1", titrant = "acid/A1", cumulative = ["0.5 mL", "1 mL", "2 mL"],
           read = "PAbsorbance", instrument = "reader"),
        ST("settle", "hold"; after = "titr", min = "5 minute"),
    ]; description = "Titrate a medium with acid and read after each addition.",
       roles = [Role("water", description = "deionized water"), "salt", "acid", "a", "reader"])
end

function neutralization_protocol()
    Protocol("neutralization", Step[
        ST("src1", "make_solution"; vessel = "t1/A1", solutes = [Dict("source" => "salt/A1", "mass" => "2 g")], diluent = "water/A1", volume = "50 mL"),
        ST("src2", "make_solution"; vessel = "t2/A1", solutes = [Dict("source" => "buffer/A1", "mass" => "3 g")], diluent = "water/A1", volume = "50 mL"),
        ST("titrant", "dilute_to_concentration"; source = "acid/A1", destination = "t3/A1", diluent = "water/A1",
           reagent = "stacid", concentration = "1 mol/L", volume = "50 mL"),
        ST("check", "manual_mark"; text = "the deck must match the diagram"),
        ST("deck", "load_deck"; items = [Dict("child" => k, "parent" => "bench") for k in ("plate", "t1", "t2", "t3")]),
        ST("cast", "pourcast"; name = "neutralization", instrument = "reader",
           transfers = [Dict("source" => "t1/A1", "destination" => "plate/A1", "quantity" => "1 mL"),
                        Dict("source" => "t2/A1", "destination" => "plate/A2", "quantity" => "1 mL"),
                        Dict("source" => "t3/A1", "destination" => "plate/B1", "quantity" => "1 mL"),
                        Dict("source" => "t3/A1", "destination" => "plate/B2", "quantity" => "1 mL")]),
        ST("ph", "read_plate"; plate = "plate", read = "PAbsorbance", wells = ["A1", "A2", "B1", "B2"], instrument = "reader"),
    ]; roles = ["water", "salt", "buffer", "acid", "t1", "t2", "t3", "plate", "bench", "reader"])
end

function growth_stage_protocols()
    P(name, steps; after = String[]) = Protocol(name, steps; roles = ROLE_NAMES, after)
    stage1 = [ST("medium", "transfer"; source = "water/A1", destination = "culture/A1", quantity = "5 mL"),
              ST("overnight", "start_culture"; stock = "gstock/A1", vessel = "culture/A1", workspace = "bench", storage = "freezer",
                 incubator = "incubator", environment = [Dict("attribute" => "Temperature", "value" => "37 °C")], duration = "16 hr")]
    stage2 = [ST("wash", "wash"; vessel = "culture/A1", method = "centrifuge", medium = "water/A1", volume = "5 mL", cycles = 2,
                 residual = "0.5 mL", centrifuge = "centrifuge", time = "5 minute", waste = "waste/A1")]
    stage3 = [ST("media", "pourcast"; name = "growth media", instrument = "reader", loading = [Dict("child" => "plate", "parent" => "bench")],
                 transfers = [Dict("source" => "water/A1", "destination" => "plate/$w", "quantity" => "1 mL") for w in ("A1", "A2", "A3")])]
    stage4 = [ST("inoc$k", "inoculate"; source = "culture/A1", destination = "plate/A$k", volume = "100 µL") for k in 1:3]
    stage5 = [ST("growth", "kinetic_read"; plate = "plate", read = "PAbsorbance", interval = "30 minute", count = 3, setup = "robotic",
                 reader = "reader", incubator = "incubator", wells = ["A1", "A2", "A3"])]
    return [P("overnight culture", stage1), P("culture preparation", stage2; after = ["overnight culture"]),
            P("media preparation", stage3; after = ["culture preparation"]), P("inoculation", stage4; after = ["media preparation"]),
            P("incubation and monitoring", stage5; after = ["inoculation"])]
end
