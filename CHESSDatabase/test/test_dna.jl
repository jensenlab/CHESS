# DNA is defined in the database: recorded by name, corrected without changing its ID, and never
# erased by a value with empty fields.
@testset "DNA components" begin
    plasmid = DNA("pDatabase";sequence="ACGTACGT",topology=:circular,strandedness=:double)
    id = CHESSDatabase.get_component_id(plasmid)
    plate = generate_location(WP96)
    upload(move_into!,generate_location("DNA room"),plate)
    well = plate[1,1]
    upload(observe!,well,DNA("pDatabase"),2u"µg") # a bare name does not erase the sequence
    @test dna_sequence(get_dna("pDatabase")) == "ACGTACGT"
    @test_throws ArgumentError get_dna("pUnknown")
    t_before = Dates.now()
    sleep(0.1)

    @test CHESSDatabase.upload_component(DNA("pDatabase";sequence="ACGTACGTAA",notes="corrected")) == id
    corrected = get_dna("pDatabase")
    @test dna_sequence(corrected) == "ACGTACGTAA" && dna_length(corrected) == 10
    @test topology(corrected) == :circular && corrected.notes == "corrected"
    @test molecular_weight(corrected) > molecular_weight(plasmid)
    @test molecular_weight(get_dna("pDatabase";time=t_before)) == molecular_weight(plasmid)
    @test CHESSDatabase.upload_component(DNA("pDatabase")) == id
    @test dna_sequence(get_dna("pDatabase")) == "ACGTACGTAA"
    @test nrow(definition_history("Reagent",id)) == 2
    @test nrow(query_db("SELECT * FROM Reagents WHERE Name = 'pDatabase'")) == 1

    seq_id = CHESSDatabase.get_last_sequence_id()
    held = CHESSCore.stock(CHESSDatabase.reconstruct_contents(location_id(well),seq_id))
    @test only(keys(CHESSCore.solids(held))) isa DNA
    @test dna_sequence(only(keys(CHESSCore.solids(held)))) == "ACGTACGTAA"
end
