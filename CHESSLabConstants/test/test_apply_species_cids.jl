# The developer script that writes PubChem IDs into species files (tools/apply_species_cids.jl).
include(joinpath(@__DIR__,"..","tools","apply_species_cids.jl"))

@testset "apply_species_cids: adding the ID to a species file" begin
    @test add_cid("display_name = \"Ampicillin(cation)\"\ncharge = 1\nformula = \"C16H20N3O4S\"\n",6249) ==
        "display_name = \"Ampicillin(cation)\"\ncharge = 1\nformula = \"C16H20N3O4S\"\npubchemid = 6249\n"
    # a file without a final newline, and one with a comment on top
    @test add_cid("# L-aspartic acid + H+\ncharge = 1",5960) == "# L-aspartic acid + H+\ncharge = 1\npubchemid = 5960\n"
    # a file that already has an ID is reported, not changed
    @test add_cid("charge = 0\npubchemid = 1004\n",1) === :has_cid
end

@testset "apply_species_cids: decisions files and files on disk" begin
    dir = mktempdir()
    csv = joinpath(dir,"decisions.csv")
    write(csv,"label,decision,cid,notes\nAmpicillinCation,cid,6249,\"parent, neutral\"\nFoo,skip,,\nBar,cid,594.0,\n")
    @test read_decisions(csv) == Dict("AmpicillinCation"=>6249,"Bar"=>594)
    write(csv,"label,decision,cid\nA,cid,notanumber\n")
    @test_throws ErrorException read_decisions(csv)
    write(csv,"label,decision,cid\nA,cid,1\nA,cid,2\n")
    @test_throws ErrorException read_decisions(csv)

    species = mkpath(joinpath(dir,"species"))
    write(joinpath(species,"A.toml"),"display_name = \"a\"\ncharge = 0\nformula = \"H2\"\n")
    write(joinpath(species,"B.toml"),"display_name = \"b\"\ncharge = 1\nformula = \"H\"\n")
    write(joinpath(species,"C.toml"),"display_name = \"c\"\ncharge = 0\nformula = \"H2O\"\npubchemid = 962\n")
    before = read(joinpath(species,"A.toml"),String)
    changed = redirect_stdout(devnull) do
        dry = apply_decisions(Dict("A"=>1,"B"=>2,"C"=>3,"D"=>4),species;write=false)
        @test dry == ["A","B"] && read(joinpath(species,"A.toml"),String) == before
        apply_decisions(Dict("A"=>1,"B"=>2,"C"=>3,"D"=>4),species;write=true)
    end
    @test changed == ["A","B"]
    @test read(joinpath(species,"A.toml"),String) == before * "pubchemid = 1\n"
    @test read(joinpath(species,"C.toml"),String) == "display_name = \"c\"\ncharge = 0\nformula = \"H2O\"\npubchemid = 962\n"
end
