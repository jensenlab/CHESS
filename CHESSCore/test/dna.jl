@testset "DNA" begin
    seq = "ACGTTGCAAN"
    plasmid = DNA("pTest";sequence=lowercase(seq),topology=:circular,strandedness=:double,notes="test")
    @test plasmid isa AbstractSolid
    @test dna_sequence(plasmid) == seq
    @test dna_length(plasmid) == 10
    @test topology(plasmid) == :circular && strandedness(plasmid) == :double
    @test ismissing(density(plasmid))

    # identity is the name
    @test plasmid == DNA("pTest")
    @test hash(plasmid) == hash(DNA("pTest"))
    @test plasmid != DNA("pOther")
    @test plasmid != Solid("pTest",missing,missing)

    # molecular weight: each strand, hydroxyl ends on linear strands, entered value first
    mass(x) = ustrip(u"g/mol",molecular_weight(x))
    single(s,t) = DNA("x";sequence=s,topology=t,strandedness=:single)
    @test mass(single("ACGT",:linear)) ≈ 313.21+289.18+329.21+304.20-61.96
    @test mass(single("ACGT",:circular)) ≈ 313.21+289.18+329.21+304.20
    @test mass(DNA("x";sequence="AA",topology=:linear,strandedness=:double)) ≈ 2*313.21+2*304.20-2*61.96
    @test mass(single("N",:circular)) ≈ (313.21+289.18+329.21+304.20)/4
    @test mass(DNA("x";length=1000,strandedness=:double)) ≈ 2000*(313.21+289.18+329.21+304.20)/4
    @test mass(DNA("x";sequence=seq,molecular_weight=5000u"g/mol")) == 5000
    @test ismissing(molecular_weight(DNA("x")))
    @test ismissing(molecular_weight(DNA("x";length=10)))
    @test ismissing(molecular_weight(DNA("x";sequence=seq,strandedness=:double)))

    @test_throws ArgumentError DNA(" ")
    @test_throws ArgumentError DNA("x";sequence="ACGU")
    @test_throws ArgumentError DNA("x";sequence="")
    @test_throws ArgumentError DNA("x";sequence="ACGT",length=5)
    @test_throws ArgumentError DNA("x";length=0)
    @test_throws ArgumentError DNA("x";topology=:square)
    @test_throws ArgumentError DNA("x";strandedness=:triple)
    @test_throws ArgumentError DNA("x";molecular_weight=0u"g/mol")

    # stocks track DNA by mass alongside other solids
    water = Liquid("water",18.015u"g/mol",1.0u"g/mL")
    st = 2u"µg"*plasmid + 1u"mL"*water
    @test st isa Solution
    @test plasmid in st
    @test (0.5*st) ≈ 1u"µg"*DNA("pTest") + 0.5u"mL"*water
    moles = 1u"nmol"*plasmid
    @test uconvert(u"g",CHESSCore.quantity(moles,plasmid)) ≈ uconvert(u"g",1u"nmol"*molecular_weight(plasmid))

    # text formats mark DNA with a prefix
    @test CHESSCore.component_to_string(plasmid) == "dna:pTest"
    @test CHESSCore.string_to_component("dna:pTest",u"g/L") == plasmid
    @test CHESSCore.string_to_component("dna:pTest",Solid) isa DNA
    dry = 2u"µg"*plasmid
    @test CHESSCore.dict_to_stock(CHESSCore.stock_to_dict(dry)) ≈ dry
end
