using CHESSCore, CHESSLabConstants, Test, Unitful

# The product data in `library/` as loaded by `register_lab`.
const P = CHESSCore

@testset "Product library loads" begin
    @test length(P.entries(P.Material)) >= 10
    for m in ("polypropylene","polystyrene","polyethylene","polycarbonate","borosilicate_glass","silicone","cyclic_olefin_copolymer","ptfe","aluminium","stainless_steel")
        @test P.lookup_entry(P.Material,m) isa P.Material
    end
    @test P.lookup_entry(P.HoldingInterface,"SBSFootprint") isa P.HoldingInterface
    @test length(P.entries(P.HoldingInterface)) >= 10
    @test length(P.entries(P.LabwareProduct)) >= 30
    @test length(P.entries(P.InstrumentConfiguration)) >= 6
end

@testset "Every former labware kind has a product with the same name" begin
    kinds = ["TipReservoir","WP96","WP384","DeepWP96","DeepReservoir","DeepWellColumn","DeepWellRow","Reservoir25mL","Reservoir100mL",
        "brPCR96","PCRTube","PCR8Strip","BreakawayPCRWafer","BreakawayPCRPlate","PCRRack","QPCRPlate96","MagPlate","Conical50","Conical15",
        "CultureTube10mL","Bottle1L","Bottle500mL","Bottle250mL","FilterBottle1L","AltemisTube","AltemisBox","MatrixTube","MatrixBox",
        "NimbusPlateRack","NimbusConical50Rack","NimbusConical15Rack","MantisConicalHolder","TempestHolder"]
    for k in kinds
        @test P.lookup_entry(P.LabwareProduct,k) isa P.LabwareProduct
    end
end

@testset "Every former instrument kind has an instrument product" begin
    for k in ["Autoclave","Freezer","UltraLowFreezer","Refrigerator","Minifridge","BioSpa","Epoch2","Cytation5","Cytation10","SynergyH1","Cobra","PlateMaster","Incubator","Mantis","Nimbus",
              "ProFlex","QuantStudio","SimpliAmp","Tempest","AnaerobicChamber","PanopticonChamber","PlateCarousel","PlateStack","PlateCrane","Balance","PrecisionBalance","CentrifugeST8R","CentrifugeXPro","ShakingIncubator","CO2Incubator",
              "Microwave","HeatStirPlate","StirPlate","pHMeter","MilliQStation"]
        @test P.lookup_entry(P.InstrumentProduct,k) isa P.InstrumentProduct
    end
end

@testset "Wells and sources" begin
    wp96 = P.lookup_entry(P.LabwareProduct,"WP96")
    @test count(s -> s.fused,wp96.slots) == 96
    @test wp96.well.capacity == 360u"µL"
    c15 = P.lookup_entry(P.LabwareProduct,"Conical15")
    @test c15.well.capacity == 15u"mL"
    @test c15.sterile === true
    @test P.product_property(c15,"body",:max_temperature) == uconvert(u"K",120u"°C")
    @test P.product_property_source(c15,"body",:max_temperature) isa P.DocumentSource
    # a value no source supports is unknown, never a default
    @test ismissing(P.lookup_entry(P.LabwareProduct,"QPCRPlate96").body)
    @test ismissing(P.lookup_entry(P.LabwareProduct,"Bottle500mL").sterile)
    @test P.lookup_entry(P.LabwareProduct,"FilterBottle1L").sources.body isa P.EstimateSource
end

@testset "Instrument capabilities come from heads" begin
    cobra = P.lookup_entry(P.InstrumentProduct,"Cobra")
    @test P.is_capable(cobra)
    @test transfer! in P.performable_operations(cobra)
    freezer = P.lookup_entry(P.InstrumentProduct,"Freezer")
    @test P.actuatable_attributes(freezer) == Set([:Temperature])
    @test P.actuatable_attributes(P.lookup_entry(P.InstrumentProduct,"BioSpa")) == Set([:Temperature,:Humidity,:CO2,:LinearShaking])
    @test P.readable_types(P.lookup_entry(P.InstrumentProduct,"Epoch2")) == Set([:Absorbance,:Fluorescence])
    @test P.readable_types(P.lookup_entry(P.InstrumentProduct,"pHMeter")) == Set([:pH])
    @test !P.is_capable(P.lookup_entry(P.InstrumentProduct,"Microwave"))
    # the Nimbus takes its head from the configuration
    nimbus = P.lookup_entry(P.InstrumentProduct,"Nimbus")
    @test !P.is_capable(nimbus)
    @test P.is_capable(P.lookup_entry(P.InstrumentConfiguration,"nimbus"))
    @test P.is_capable(P.lookup_entry(P.InstrumentConfiguration,"nimbus_four_channel"))
end

@testset "Thermal cycler blocks fit PCR labware by cells" begin
    proflex = P.lookup_entry(P.InstrumentProduct,"ProFlex")
    simpliamp = P.lookup_entry(P.InstrumentProduct,"SimpliAmp")
    occ(n) = P.Occupant(P.lookup_entry(P.LabwareProduct,n))
    block1 = only(s for s in proflex.slots if s.name == "block_1")
    block = only(s for s in simpliamp.slots if s.name == "block")
    @test P.occupancy(block1,Set(P.fit(block1,occ("PCRTube"),P.Placement()).cells)) == 1//32
    @test P.occupancy(block1,Set(P.fit(block1,occ("PCR8Strip"),P.Placement()).cells)) == 1//4
    @test P.occupancy(block1,Set(P.fit(block1,occ("BreakawayPCRWafer"),P.Placement()).cells)) == 1//1
    @test P.occupancy(block,Set(P.fit(block,occ("PCRTube"),P.Placement()).cells)) == 1//96
    @test P.occupancy(block,Set(P.fit(block,occ("PCR8Strip"),P.Placement()).cells)) == 1//12
    @test P.occupancy(block,Set(P.fit(block,occ("BreakawayPCRWafer"),P.Placement()).cells)) == 1//3
    @test P.occupancy(block,Set(P.fit(block,occ("BreakawayPCRPlate"),P.Placement()).cells)) == 1//1
    @test !P.fit(block1,occ("BreakawayPCRPlate"),P.Placement()).allowed
end

@testset "Tempest takes plates in stacks of 12" begin
    tempest = P.lookup_entry(P.InstrumentProduct,"Tempest")
    stack = only(s for s in tempest.slots if s.name == "input_stack")
    @test stack.form isa P.Stack && stack.form.capacity == 12
end

@testset "Configurations install fixtures and heads" begin
    nimbus = P.lookup_entry(P.InstrumentConfiguration,"nimbus")
    @test any(i -> i.product.name == "NimbusTipRack" && i.slot == "position_4",nimbus.installed)
    @test count(i -> i.product.name == "NimbusConical50Rack",nimbus.installed) == 6
    h = P.lookup_entry(P.InstrumentConfiguration,"eight_channel_horizontal")
    @test only(h.installed).placement.rotation == 90
    @test only(P.lookup_entry(P.InstrumentConfiguration,"eight_channel_vertical").installed).placement.rotation == 0
    @test P.lookup_entry(P.InstrumentConfiguration,"mantis").instrument.name == "Mantis"
end

@testset "Compatibility matrix on the library" begin
    m = P.compatibility_matrix(P.lookup_entry(P.InstrumentProduct,"Cobra"))
    @test any(r -> r.product == "WP96" && r.verdict in (:accepted,:accepted_unknown_geometry),m.rows)
    @test !any(r -> r.product == "Conical15",m.rows)
    rack = P.compatibility_matrix(P.lookup_entry(P.LabwareProduct,"NimbusConical50Rack"))
    @test any(r -> r.product == "Conical50",rack.rows)
    @test !any(r -> r.product == "Conical15",rack.rows)
end

@testset "Library load prints no unknown-geometry warnings" begin
    out = IOBuffer()
    run(pipeline(`$(Base.julia_cmd()) --project=$(dirname(Base.active_project())) -e "using CHESSLabConstants"`;stdout=out,stderr=out))
    @test !occursin("Unknown geometry",String(take!(out)))
end
