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

# A strain keeps its ID through corrections to its entry; each change stores a snapshot of the entry with its
# taxon, constructs and the species of its marker agents, and an experiment reads the one current at its time.
@testset "strain definition snapshots" begin
    mktempdir() do dir
        write(joinpath(dir,"snapagent.toml"),"display_name = \"snapagent\"\nphase = \"solid\"\n\n[composition]\nformula = \"C18H36N4O11\"\n")
        CHESSCore.register!(CHESSCore.load_entry(ReagentEntry,joinpath(dir,"snapagent.toml")))
    end
    CHESSCore.register!(Taxon("snap_taxon";scientific_name="Snapax testis",
        properties=Dict(:growth_temperature => Property(37u"°C",EstimateSource("snapshot test")))))
    CHESSCore.register!(Construct("snap_plasmid","plasmid",missing,missing,missing,"sequences/snap_plasmid.gb",
        [Marker("resistance","snapagent","snap_plasmid")],[Alias("sheet","snap plasmid (Δ)")],missing))
    entry(genotype) = StrainEntry("snap_strain";taxon="snap_taxon",genotype=genotype,constructs=["snap plasmid (Δ)"],
        markers=[Marker("resistance","snapagent",missing)],
        properties=Dict(Symbol("selection.snapagent") => Property(50u"µg/mL",EstimateSource("snapshot test"))))
    CHESSCore.register!(entry("first"))

    id = CHESSDatabase.get_component_id(Strain("snap_strain"))
    @test CHESSDatabase.get_component_id(Strain("snap_strain")) == id
    @test nrow(definition_history("Strain",id)) == 1 # an unchanged definition is not stored again
    d = get_strain_definition("snap_strain")
    @test d["kind"] == "strain" && d["registered"] && d["genotype"] == "first" && d["taxon"]["scientific_name"] == "Snapax testis"
    @test d["taxon"]["properties"]["growth_temperature"]["value"]["value"] ≈ 310.15 # stored in the preferred unit
    @test d["properties"]["selection.snapagent"]["value"]["unit"] == "kg/m^3"
    @test only(d["constructs"])["name"] == "snap_plasmid" && only(d["constructs"])["sequence"] == "sequences/snap_plasmid.gb" # a link, not the sequence
    @test only(only(d["constructs"])["markers"])["species"][1]["name"] == "snapagent" # the species of the agent
    @test d["markers"][1]["location"] === nothing # an unknown location is stored as null

    t_before = Dates.now()
    sleep(0.1)
    delete!(CHESSCore.registry(StrainEntry).entries,"snap_strain"); delete!(CHESSCore.registry(StrainEntry).definitions,"snap_strain")
    CHESSCore.register!(entry("second"))
    @test CHESSDatabase.get_component_id(Strain("snap_strain")) == id
    @test nrow(definition_history("Strain",id)) == 2
    @test get_strain_definition("snap_strain";time=t_before)["genotype"] == "first"
    @test get_strain_definition("snap_strain")["genotype"] == "second"
    @test_throws ArgumentError get_strain_definition("never_uploaded")

    # a strain with no registered entry is its name only
    bare = CHESSDatabase.get_component_id(Strain("snap_unregistered"))
    @test get_strain_definition("snap_unregistered") == Dict("format" => 1,"kind" => "strain","name" => "snap_unregistered","registered" => false)
    @test nrow(definition_history("Strain",bare)) == 1
    @test CHESSDatabase.get_component(id) == Strain("snap_strain")
    delete!(CHESSCore.registry(StrainEntry).entries,"snap_strain"); delete!(CHESSCore.registry(StrainEntry).definitions,"snap_strain")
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

# Libraries that define one name alike share its component; libraries that differ have components of their own.
@testset "shared components" begin
    function make_library(name,formula;deps=String[])
        dir = mktempdir()
        project = "name = \"$name\"\nuuid = \"11111111-2222-3333-4444-$(lpad(string(abs(hash(name)) % 10^12),12,'0'))\"\nversion = \"1.0.0\"\nlibrary_schema = 1\n"
        isempty(deps) || (project *= "[deps]\n"*join(("$d = \"11111111-2222-3333-4444-000000000000\"" for d in deps),"\n")*"\n")
        write(joinpath(dir,"Project.toml"),project)
        mkpath(joinpath(dir,"library","species"))
        write(joinpath(dir,"library","species","shared_ion.toml"),"display_name = \"Shared ion\"\ncharge = 1\nformula = \"$formula\"\n")
        CHESSCore.load_library(joinpath(dir,"library"))
    end
    origin(id) = query_db("SELECT Origin FROM Species WHERE ID = ?",(id,))[1,1]
    species_name(id) = query_db("SELECT Name FROM Species WHERE ID = ?",(id,))[1,1]

    make_library("SharedA","Na")
    sodium = Species("Shared ion",1,"Na")
    id = CHESSDatabase.get_species_id(sodium)
    @test origin(id) == "SharedA"
    make_library("SharedB","Na";deps=["SharedA"])
    @test CHESSDatabase.get_species_id(sodium) == id
    @test origin(id) == "SharedA,SharedB"
    @test nrow(query_db("SELECT * FROM Species WHERE Name LIKE '%Shared ion'")) == 1

    # a library that defines the name differently has a component of its own
    make_library("SharedC","K")
    potassium = Species("Shared ion",1,"K")
    id_k = CHESSDatabase.get_species_id(potassium)
    @test id_k != id
    @test species_name(id_k) == "SharedC/Shared ion"
    @test origin(id_k) == "SharedC"
    @test CHESSDatabase.get_species_id(potassium) == id_k
    @test CHESSDatabase.get_species_id(sodium) == id
    @test species_name(id) == "Shared ion"

    # when libraries that shared a component stop agreeing, the one the other depends on keeps it
    choose(libs,rows,hash) = CHESSDatabase._choose_component(rows,libs,hash)
    row(libs,hash="old") = [(id = 7,name = "x",libraries = libs,hash = hash)]
    @test choose(["SharedA"],row(["SharedA","SharedB"]),"new") == (:update,7)  # SharedB depends on SharedA
    @test choose(["SharedB"],row(["SharedA","SharedB"]),"new") == (:new,nothing)
    @test choose(["SharedC"],row(["SharedC","SharedD"]),"new") == (:update,7)   # unrelated: first writer
    @test choose(["SharedD"],row(["SharedC","SharedD"]),"new") == (:new,nothing)
    @test choose(["SharedA"],row(["SharedA"]),"new") == (:update,7)
    @test choose(["SharedB"],row(["SharedA"],"new"),"new") == (:same,7)
end

# Libraries that shared a component stop agreeing after one of them is edited and the session is started again.
@testset "diverging after a reload" begin
    function write_library(name,formula;deps=String[],ion="Div ion")
        dir = mktempdir()
        project = "name = \"$name\"\nuuid = \"11111111-2222-3333-4444-$(lpad(string(abs(hash(name)) % 10^12),12,'0'))\"\nversion = \"1.0.0\"\nlibrary_schema = 1\n"
        isempty(deps) || (project *= "[deps]\n"*join(("$d = \"11111111-2222-3333-4444-000000000000\"" for d in deps),"\n")*"\n")
        write(joinpath(dir,"Project.toml"),project)
        mkpath(joinpath(dir,"library","species"))
        write(joinpath(dir,"library","species","div_ion.toml"),"display_name = \"$ion\"\ncharge = 1\nformula = \"$formula\"\n")
        dir
    end
    # the registry as a new session finds it: nothing of the name, then the libraries as their files stand
    function new_session(dirs...)
        reg = CHESSCore.registry(CHESSCore.SpeciesEntry)
        for key in collect(keys(reg.entries))
            endswith(key,"div_ion") && delete!(reg.entries,key)
        end
        delete!(reg.definitions,"div_ion")
        for dir in dirs
            CHESSCore.load_library(joinpath(dir,"library"))
        end
    end
    origin(id) = query_db("SELECT Origin FROM Species WHERE ID = ?",(id,))[1,1]
    stored(id) = query_db("SELECT Name FROM Species WHERE ID = ?",(id,))[1,1]
    sodium,potassium = Species("Div ion",1,"Na"),Species("Div ion",1,"K")

    first_a,first_b = write_library("DivA","Na"),write_library("DivB","Na";deps=["DivA"])
    new_session(first_a,first_b)
    id = CHESSDatabase.get_species_id(sodium)
    @test origin(id) == "DivA,DivB"

    # DivB, which depends on DivA, is edited: DivA keeps the component, DivB gets one of its own
    new_session(first_a,write_library("DivB","K";deps=["DivA"]))
    @test CHESSDatabase.get_species_id(sodium) == id
    id_b = CHESSDatabase.get_species_id(potassium)
    @test id_b != id && stored(id_b) == "DivB/Div ion" && origin(id_b) == "DivB"
    @test origin(id) == "DivA" && stored(id) == "Div ion"
    # started again with the same files, each finds its own component
    @test CHESSDatabase.get_species_id(potassium) == id_b
    @test CHESSDatabase.get_species_id(sodium) == id
    @test nrow(definition_history("Species",id)) == 1

    # two libraries with no dependency between them: the first to write the component keeps it
    other_na,other_k = Species("Div other",1,"Na"),Species("Div other",1,"K")
    dir_c = write_library("DivC","Na";ion="Div other")
    new_session(dir_c,write_library("DivD","Na";ion="Div other"))
    id_c = CHESSDatabase.get_species_id(other_na)
    @test origin(id_c) == "DivC,DivD"
    new_session(dir_c,write_library("DivD","K";ion="Div other"))
    @test CHESSDatabase.get_species_id(other_na) == id_c
    id_d = CHESSDatabase.get_species_id(other_k)
    @test id_d != id_c && origin(id_c) == "DivC" && origin(id_d) == "DivD"
end

# A reagent, like a species, is shared by the libraries that define it alike and split when they stop agreeing. A
# reagent edited in the session, which no library defines, corrects the component of its name.
@testset "reagent divergence" begin
    function write_library(name,density;deps=String[])
        dir = mktempdir()
        project = "name = \"$name\"\nuuid = \"11111111-2222-3333-4444-$(lpad(string(abs(hash(name)) % 10^12),12,'0'))\"\nversion = \"1.0.0\"\nlibrary_schema = 1\n"
        isempty(deps) || (project *= "[deps]\n"*join(("$d = \"11111111-2222-3333-4444-000000000000\"" for d in deps),"\n")*"\n")
        write(joinpath(dir,"Project.toml"),project)
        mkpath(joinpath(dir,"library","reagents"))
        write(joinpath(dir,"library","reagents","rd_salt.toml"),"display_name = \"Rd salt\"\nphase = \"solid\"\ndensity = \"$density g/mL\"\n")
        dir
    end
    function new_session(dirs...)
        reg = CHESSCore.registry(CHESSCore.ReagentEntry)
        for key in collect(keys(reg.entries))
            endswith(key,"rd_salt") && delete!(reg.entries,key)
        end
        delete!(reg.definitions,"rd_salt")
        for dir in dirs
            CHESSCore.load_library(joinpath(dir,"library"))
        end
    end
    origin(id) = query_db("SELECT Origin FROM Components WHERE ID = ?",(id,))[1,1]
    stored(id) = query_db("SELECT Name FROM Reagents WHERE ComponentID = ?",(id,))[1,1]
    stored_density(id) = query_db("SELECT Density FROM Reagents WHERE ComponentID = ?",(id,))[1,1]
    salt(density) = Solid("Rd salt",missing,density*u"g/mL")

    # two libraries that define the reagent alike share its component
    a,b = write_library("RdA",2.0),write_library("RdB",2.0;deps=["RdA"])
    new_session(a,b)
    id = CHESSDatabase.get_component_id(salt(2.0))
    @test origin(id) == "RdA,RdB"

    # RdB, which depends on RdA, is edited: RdA keeps the component and its history, RdB gets one of its own
    new_session(a,write_library("RdB",2.5;deps=["RdA"]))
    @test CHESSDatabase.get_component_id(salt(2.0)) == id
    id_b = CHESSDatabase.get_component_id(salt(2.5))
    @test id_b != id && stored(id_b) == "RdB/Rd salt" && origin(id_b) == "RdB"
    @test origin(id) == "RdA" && stored(id) == "Rd salt"
    @test stored_density(id) == 2.0 && stored_density(id_b) == 2.5
    # started again with the same files, each finds its own component
    @test CHESSDatabase.get_component_id(salt(2.5)) == id_b
    @test CHESSDatabase.get_component_id(salt(2.0)) == id
    @test nrow(definition_history("Reagent",id)) == 1

    # a reagent edited in the session matches no library: it corrects the component of its plain name ...
    @test CHESSDatabase.get_component_id(salt(3.0)) == id
    @test stored_density(id) == 3.0 && origin(id) == "RdA"
    @test nrow(definition_history("Reagent",id)) == 2
    @test stored_density(id_b) == 2.5
    # ... and the library's own definition takes the component back, as a correction of its own
    @test CHESSDatabase.get_component_id(salt(2.0)) == id
    @test stored_density(id) == 2.0
    @test nrow(definition_history("Reagent",id)) == 3
    @test origin(id) == "RdA" && origin(id_b) == "RdB"
end
