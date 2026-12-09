using Test, CHESSCore, CHESSLibrary, CHESSReference, Pourfecto

@testset "CHESSReference" begin
    @test CHESSReference in CHESSCore.labmodules
    # every run settings entry of the package becomes a configuration, with the deck layout it names
    for s in CHESSCore.entries(PourfectoSettings)
        @test haskey(configurations,s.name)
    end
    @test Set(s.name for s in CHESSCore.entries(PourfectoDeck) if s.name in ("nimbus","nimbus_four_channel")) == Set(["nimbus","nimbus_four_channel"])
    for k in ("nimbus","nimbus_four_channel")
        c = CHESSCore.lookup_entry(CHESSCore.InstrumentConfiguration,k)
        @test CHESSCore.is_capable(c)
        @test CHESSCore.performable_operations(c) == Set([CHESSCore.transfer!])
    end
    nimbus = CHESSCore.lookup_entry(CHESSCore.InstrumentConfiguration,"nimbus")
    @test any(i -> i.product.name == "NimbusTipRack" && i.slot == "position_4",nimbus.installed)
    @test count(i -> i.product.name == "NimbusConical50Rack",nimbus.installed) == 6
end
