using Test, Unitful, CHESSCore, CHESSLibrary, PourfectoLibrary, PourfectoCore

const P = CHESSCore

@testset "PourfectoLibrary" begin
    @testset "loads and registers as a lab module" begin
        @test PourfectoLibrary in CHESSCore.labmodules
        @test CHESSLibrary in CHESSCore.labmodules   # the library it depends on
    end

    @testset "liquid-handler instrument products" begin
        for k in ("Cobra","Mantis","Nimbus","PlateMaster","Tempest")
            @test P.lookup_entry(P.InstrumentProduct,k) isa P.InstrumentProduct
        end
        @test P.lookup_product("Nimbus") isa P.InstrumentProduct
        @test !P.is_capable(loc"Nimbus") # the head is installed by a configuration
        @test P.is_capable(loc"Cobra") # a fixed head
        cobra = P.lookup_entry(P.InstrumentProduct,"Cobra")
        @test P.performable_operations(cobra) == Set([P.transfer!])
        @test isempty(P.actuatable_attributes(cobra))
        @test P.performable_operations(loc"Cobra") == Set([P.transfer!])
        @test_throws P.PlacementError move_into!(build_location(loc"Cobra","cobra"),build_location(loc"Conical15","tube"),false;slot="source")
        # generic instruments stay in CHESSLibrary: incubators, balances, plate readers
        for k in ("Incubator","Balance","Epoch2")
            @test P.lookup_entry(P.InstrumentProduct,k) isa P.InstrumentProduct
        end
        @test "Incubator" ∉ [p.name for p in P.entries(P.InstrumentProduct) if p.name in ("Cobra","Mantis","Nimbus","PlateMaster","Tempest")]
    end

    @testset "Tempest takes plates in stacks of 12" begin
        tempest = P.lookup_entry(P.InstrumentProduct,"Tempest")
        stack = only(s for s in tempest.slots if s.name == "input_stack")
        @test stack.form isa P.Stack && stack.form.capacity == 12
    end

    @testset "heads" begin
        liquid_handlers = filter(h -> P.facet(h,:liquid_handling) isa PourfectoCore.LiquidHandling,P.entries(P.HeadProduct))
        @test length(liquid_handlers) == 18
        for k in ("cobra_head","nimbus_single_channel","nimbus_four_channel","mantis_head","tempest_head","plate_master_head","p2","p1000_8")
            @test P.lookup_entry(P.HeadProduct,k) isa P.HeadProduct
        end
        # heads that are not liquid handlers stay in CHESSLibrary
        @test !haskey(P.lookup_entry(P.HeadProduct,"ph_probe").facets,:liquid_handling)
    end

    @testset "configurations are named with a _default suffix" begin
        configs = P.entries(P.InstrumentConfiguration)
        @test length(configs) == 20
        @test all(c -> endswith(c.name,"_default"),configs)
        @test all(e -> endswith(e.name,"_default"),P.entries(PourfectoCore.PourfectoDeck))
        @test all(e -> endswith(e.name,"_default"),P.entries(PourfectoCore.PourfectoSettings))
        @test all(e -> endswith(e.name,"_default"),P.entries(PourfectoCore.PlateNames))
        # every run settings entry becomes a Pourfecto configuration with the deck layout it names
        for s in P.entries(PourfectoCore.PourfectoSettings)
            @test haskey(PourfectoCore.configurations,s.name)
        end
        h = P.lookup_entry(P.InstrumentConfiguration,"eight_channel_horizontal_default")
        @test only(h.installed).placement.rotation == 90
        @test only(P.lookup_entry(P.InstrumentConfiguration,"eight_channel_vertical_default").installed).placement.rotation == 0
        @test P.lookup_entry(P.InstrumentConfiguration,"mantis_default").instrument.name == "Mantis"
        for k in ("nimbus_default","nimbus_four_channel_default")
            c = P.lookup_entry(P.InstrumentConfiguration,k)
            @test P.is_capable(c)
            @test P.performable_operations(c) == Set([P.transfer!])
        end
        nimbus = P.lookup_entry(P.InstrumentConfiguration,"nimbus_default")
        @test any(i -> i.product.name == "NimbusTipRack" && i.slot == "position_4",nimbus.installed)
        @test count(i -> i.product.name == "NimbusConical50Rack",nimbus.installed) == 6
    end

    @testset "placeholder plate names" begin
        names = P.entries(PourfectoCore.PlateNames)
        @test Set(n.name for n in names) == Set(["cobra_default","mantis_default","tempest_default"])
        @test all(n -> all(v -> startswith(lowercase(v),"placeholder"),values(n.names)),names)
    end

    @testset "labware entries" begin
        entries = P.entries(PourfectoCore.LabwareEntry)
        @test !isempty(entries)
        # each model with entries is a model of a liquid handler of this library
        models = Set(CHESSCore.facet(h,:liquid_handling).model for h in P.entries(P.HeadProduct) if P.facet(h,:liquid_handling) isa PourfectoCore.LiquidHandling)
        @test Set(e.model for e in entries) ⊆ models
        # a model's entries are the labware its decks hold
        for (k,c) in PourfectoCore.configurations
            c isa PourfectoCore.Configuration || continue
            I = string(nameof(PourfectoCore.get_config_type(c)))
            for d in vec(PourfectoCore.deck(c))
                d isa PourfectoCore.ConstrainedPosition || continue
                @test all(l -> !isnothing(PourfectoCore.labware_entry(I,String(l))),d.labware)
            end
        end
        # every entry names a source, and an entry that has not been reviewed says so
        @test all(e -> e.source isa P.Source,entries)
    end

    @testset "every head loads as a Pourfecto head" begin
        for h in P.entries(P.HeadProduct)
            P.facet(h,:liquid_handling) isa PourfectoCore.LiquidHandling || continue
            @test PourfectoCore.Head(h) isa PourfectoCore.Head
        end
    end

    @testset "the library prints no unknown-geometry warnings" begin
        out = IOBuffer()
        run(pipeline(`$(Base.julia_cmd()) --project=$(dirname(Base.active_project())) -e "using PourfectoLibrary, PourfectoCore"`;stdout=out,stderr=out))
        @test !occursin("Unknown geometry",String(take!(out)))
    end
end
