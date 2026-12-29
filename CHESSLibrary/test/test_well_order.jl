# The order of the wells of every product, pinned: `children` and `wells` of a labware of wells are the same
# rows × columns matrix, column by column (index 2 is B1), and a single well is A1.
using CHESSCore, CHESSLibrary, Test

@testset "Well order" begin
    grids = Dict(
        "WP96" => (8,12), "DeepWP96" => (8,12), "Corning3370" => (8,12), "Nunc165305" => (8,12),
        "brPCR96" => (8,12), "QPCRPlate96" => (8,12), "BreakawayPCRPlate" => (8,12),
        "WP384" => (16,24), "Corning3680" => (16,24),
        "BreakawayPCRWafer" => (8,4), "PCR8Strip" => (8,1), "DeepWellRow" => (8,1), "DeepWellColumn" => (1,12),
        ["$n" => (1,1) for n in ("Conical15","Conical50","CultureTube10mL","AltemisTube","MatrixTube","PCRTube",
                                  "Bottle1L","Bottle500mL","Bottle250mL","FilterBottle1L","Reservoir25mL",
                                  "Reservoir100mL","DeepReservoir","TipReservoir","HamiltonTip1000")]...)

    wellproducts = [n for (n,p) in CHESSCore.registry(CHESSCore.LabwareProduct).entries if any(s -> s.fused,p.slots)]
    @test issubset(keys(grids),wellproducts)

    @testset "$product" for (product,(rows,cols)) in grids
        lw = build_location(CHESSCore.lookup_product(product),"x")
        expected = [plate_namer(r,c) for r in 1:rows, c in 1:cols]
        @test children(lw) isa Matrix
        @test size(children(lw)) == (rows,cols)
        @test CHESSCore.name.(children(lw)) == expected
        @test children(lw) == wells(lw)
        @test all(i -> lw[i] === children(lw)[i],1:rows*cols)
    end

    # a labware with open slots holds only what is placed in it
    @testset "racks and decks" begin
        rack = build_location(loc"NimbusConical50Rack","rack")
        @test children(rack) isa Vector && isempty(children(rack))
        a, b = build_location(loc"Conical50","a"), build_location(loc"Conical50","b")
        move_into!(rack,a;slot="B1"); move_into!(rack,b;slot="A2")
        @test children(rack) == [a,b]
        @test CHESSCore.slot.(children(rack)) == ["B1","A2"]
    end
end
