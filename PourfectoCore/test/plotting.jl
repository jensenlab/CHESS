using PourfectoCore, CHESSCore, CHESSRendering, Test

@testset "Plotting: decks built in code" begin
    empty_pos = EmptyPosition("tip rack")
    bench = UnconstrainedPosition("bench",true,true,"rectangle")
    rack = ConstrainedPosition("tube rack",Set([:Conical50]),(2,3),true,true,"circle")
    plate_pos = ConstrainedPosition("plate position",Set([:WP96]),(1,1),true,true,"rectangle")
    deck = [empty_pos,bench,rack,plate_pos]

    tube = build_location(loc"Conical50","plot_tube")
    plate = build_location(loc"WP96","plot_plate")

    layout = deck_layout(deck)
    @test layout isa CHESSRendering.SlotLayout
    names = [s.name for s in layout.slots]
    @test "tip rack" in names && "bench" in names && "plate position" in names
    @test only(filter(s -> s.name == "tip rack",layout.slots)).fixture == "not available" # an empty position is drawn as unavailable

    slotting = PourfectoCore.SlottingDict(tube=>(rack,2),plate=>(plate_pos,1))
    scene = slotting_scene(deck,slotting;title="Test deck",theme=:dark)
    @test scene isa CHESSRendering.Scene
    svg = CHESSRendering.to_svg(scene.prims,scene.width,scene.height)
    @test occursin("<svg",svg)
    @test count(p -> p.role == :item,scene.prims) == 2 # the two labware placed
    @test occursin("Plot Tube",svg) && occursin("Plot Plate",svg) # the legend names them
    @test occursin("Tube Rack/B1",svg) # slot 2 of the rack is its second well, counted down the columns
    for well in ("A1","A2","A3","B1","B2","B3")
        @test occursin(">$well<",svg) # the six slots of the rack are labelled
    end

    # an empty slotting draws the deck alone
    @test count(p -> p.role == :item,slotting_scene(deck,PourfectoCore.SlottingDict()).prims) == 0

    # a configuration without an instrument product has no geometry of its own, and the layout comes from its deck
    cfg = PourfectoCore.configurations["p200_default"]
    @test isnothing(PourfectoCore._settings_for(PourfectoCore.Configuration{PourfectoCore.SingleChannel}(PourfectoCore.head(cfg),deck)))
end
