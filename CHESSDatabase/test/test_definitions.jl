# A reagent or species keeps its ID through corrections; dated snapshots rebuild an experiment with the
# definition current at its time; the library log is append-only.
@testset "definition snapshots" begin
    sugar = Solid("snapshot sugar",180.0u"g/mol",1.59u"g/mL") # molar mass entered wrongly
    id = CHESSDatabase.get_component_id(sugar)
    plate = generate_location(WP96)
    upload(move_into!,generate_location("Snapshot room"),plate)
    well = plate[1,1]
    upload(observe!,well,sugar,0.1u"g")
    t_before = Dates.now()
    sleep(0.1)

    corrected = Solid("snapshot sugar",180.16u"g/mol",1.59u"g/mL")
    @test CHESSDatabase.get_component_id(corrected) == id
    @test CHESSDatabase.get_component_id(corrected) == id
    history = definition_history("Reagent",id)
    @test nrow(history) == 2 # the unchanged definition was not stored again
    @test history.Hash[1] != history.Hash[2]
    @test nrow(query_db("SELECT * FROM Reagents WHERE Name = 'snapshot sugar'")) == 1

    @test molecular_weight(CHESSDatabase.get_component(id;time=t_before)) == 180.0u"g/mol"
    @test molecular_weight(CHESSDatabase.get_component(id)) == 180.16u"g/mol"
    only_component(loc) = only(keys(CHESSDatabase._components(CHESSCore.stock(loc))))
    seq = CHESSDatabase.get_last_sequence_id()
    @test molecular_weight(only_component(CHESSDatabase.reconstruct_contents(location_id(well),seq,t_before))) == 180.0u"g/mol"
    @test molecular_weight(only_component(CHESSDatabase.reconstruct_contents(location_id(well),seq))) == 180.16u"g/mol"

    # a reagent's snapshot includes the species it refers to, so a corrected species is a new reagent snapshot
    na = Species("snapshot Na+",1,"Na")
    salt = Solid("snapshot salt",58.44u"g/mol",2.16u"g/mL")
    set_dissolution!(salt,Dissolution(Dict(na=>1,Species("snapshot Cl-",-1,"Cl")=>1)))
    salt_id = CHESSDatabase.get_component_id(salt)
    na_id = CHESSDatabase.get_species_id(na)
    t_species = Dates.now()
    sleep(0.1)
    salt2 = Solid("snapshot salt",58.44u"g/mol",2.16u"g/mL")
    set_dissolution!(salt2,Dissolution(Dict(Species("snapshot Na+",1,"Na";pubchemid=923)=>1,Species("snapshot Cl-",-1,"Cl")=>1)))
    @test CHESSDatabase.get_component_id(salt2) == salt_id
    @test CHESSDatabase.get_species_id(Species("snapshot Na+",1,"Na";pubchemid=923)) == na_id
    na_now(c) = only(s for s in keys(CHESSCore.dissolution(c).products) if name(s) == "snapshot Na+")
    @test ismissing(pubchemid(na_now(CHESSDatabase.get_component(salt_id;time=t_species))))
    @test pubchemid(na_now(CHESSDatabase.get_component(salt_id))) == 923
    @test ismissing(pubchemid(CHESSDatabase.get_species(na_id;time=t_species)))
    @test pubchemid(CHESSDatabase.get_species(na_id)) == 923
    @test nrow(definition_history("Species",na_id)) == 2

    # snapshots are never changed or deleted
    @test_throws SQLite.SQLiteException CHESSDatabase.execute_db("DELETE FROM Definitions")
    @test_throws SQLite.SQLiteException CHESSDatabase.execute_db("UPDATE Definitions SET Hash = 'x'")
end

@testset "library log" begin
    dir = mktempdir()
    write(joinpath(dir,"Project.toml"),"name = \"LogLibrary\"\nuuid = \"11111111-2222-3333-4444-555555555556\"\nversion = \"1.2.0\"\nlibrary_schema = 1\n")
    mkpath(joinpath(dir,"library","species"))
    write(joinpath(dir,"library","species","log_ion.toml"),"display_name = \"Log ion\"\ncharge = 1\nformula = \"Na\"\n")
    CHESSCore.load_library(joinpath(dir,"library"))
    loaded = only(filter(l -> l.name == "LogLibrary",CHESSCore.loaded_libraries()))
    @test loaded.version == v"1.2.0" && length(loaded.hash) == 64

    upload(lock!,generate_location("Log room"))
    log = library_log()
    row = only(eachrow(filter(r -> r.Library == "LogLibrary",log)))
    @test row.Version == "1.2.0" && row.Hash == loaded.hash
    upload(lock!,generate_location("Log room 2"))
    @test count(==("LogLibrary"),library_log().Library) == 1 # logged once

    # a library older than the newest one logged warns, and is logged
    old = CHESSCore.LoadedLibrary("LogLibrary",v"1.1.0",loaded.hash)
    CHESSCore._loaded_libraries["LogLibrary"] = old
    @test_logs (:warn,r"LogLibrary 1.1.0.*LogLibrary 1.2.0") upload(lock!,generate_location("Log room 3"))
    @test count(==("LogLibrary"),library_log().Library) == 2
    @test_throws SQLite.SQLiteException CHESSDatabase.execute_db("DELETE FROM LibraryLog")
    delete!(CHESSCore._loaded_libraries,"LogLibrary")
end
