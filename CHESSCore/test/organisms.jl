# Taxa, constructs and strains: the registry entries, the Strain value, lookup by name and alias, lineage,
# markers and property inheritance. The fixtures core_fixtures.jl registers (SMU_UA159, SSA_SK36 and their taxa)
# are used where a plain strain is enough; the strains below add a lineage, a construct and overrides.

const _org_source = "kind = \"document\"\ndocument = \"organism test\"\nrevision = \"2026\"\n"

fixture_entry(Construct,"pTEST1","""
kind = "plasmid"
origin = "pDL278"
host_range = "Gram-positive and Gram-negative"
""")
fixture_entry(Construct,"pTEST2","""
kind = "plasmid"
parent = "pTEST1"
sequence = "sequences/pTEST2.gb"
[[marker]]
confers = "spectinomycin resistance"
concentration = "400 µg/mL"
""")
fixture_entry(StrainEntry,"RMW_TEST1","""
display_name = "SMU UA159 pTEST2"
taxon = "Streptococcus_mutans"
parent = "SMU_UA159"
constructs = ["pTEST2"]
genotype = "pTEST2: P23:mNeonGreen"
creator = "RMW"
[[alias]]
kind = "lab"
value = "RMW-T1"
[[marker]]
confers = "kanamycin resistance"
[properties.recombinant]
value = true
[properties.recombinant.source]
$_org_source
[properties.growth_temperature]
value = "30 °C"
note = "temperature-sensitive replication"
[properties.growth_temperature.source]
$_org_source
""")
fixture_entry(StrainEntry,"RMW_TEST2","""
display_name = "SMU UA159 deletion"
taxon = "Streptococcus_mutans"
parent = "RMW_TEST1"
genotype = "dmutR1"
""")

@testset "Strain value" begin
    s = org"SMU_UA159"
    @test s isa Strain && s isa StockComponent
    @test s == Strain("SMU_UA159") && hash(s) == hash(Strain("SMU_UA159"))
    @test sprint(show,s) == "SMU_UA159"
    @test name(s) == "Streptococcus mutans UA159"
    @test_throws ArgumentError Strain("  ")

    # an unregistered strain is a valid component with nothing known about it
    adhoc = Strain("not_registered")
    @test name(adhoc) == "not_registered"
    @test strain_entry(adhoc) === nothing && taxon(adhoc) === nothing
    @test isempty(markers(adhoc)) && isempty(aliases(adhoc)) && isempty(constructs(adhoc))
    @test lineage(adhoc) == [adhoc]
    @test ismissing(property(adhoc,:growth_temperature)) && ismissing(genotype(adhoc))
    @test_throws ArgumentError property(adhoc,:no_such_property)
    @test strain_value(strain_entry(s)) == s
end

@testset "Lookup by name and alias" begin
    @test org"SMU_UA159" == org"ATCC 700610"
    @test orgparse(" (SMU_UA159) ") == org"SMU_UA159"
    @test orgparse("RMW-T1") == org"RMW_TEST1"
    @test find_strain("SSA_SK36") == org"SSA_SK36"
    err = try; find_strain("SMU_UA15"); nothing; catch e; e; end
    @test err isa ArgumentError && occursin("SMU_UA159",err.msg) # suggests the near miss
    @test_throws ArgumentError org"no_such_strain"
    @test [a.kind => a.value for a in aliases(org"SMU_UA159")] == ["ATCC" => "ATCC 700610"]
    # an unknown string becomes an unregistered strain, with a warning, when read from a string interface
    @test (@test_logs (:warn,r"not registered") string_to_component("made_up",Strain)) == Strain("made_up")
    @test string_to_component("SMU_UA159",Strain) == org"SMU_UA159"
    @test component_to_string(org"RMW_TEST1") == "RMW_TEST1"
    @test string_to_component(component_to_string(org"RMW_TEST1"),Strain) == org"RMW_TEST1"
end

@testset "Taxon and construct entries" begin
    t = taxon(org"SMU_UA159")
    @test t isa Taxon && t.scientific_name == "Streptococcus mutans" && t.ncbi_taxon_id == 1309
    @test ismissing(t.gtdb_name)
    @test taxon(org"SSA_SK36").scientific_name == "Streptococcus sanguinis"
    c = lookup_entry(Construct,"pTEST2")
    @test c.kind == "plasmid" && c.parent == "pTEST1" && c.sequence == "sequences/pTEST2.gb"
    @test only(markers(c)).location == "pTEST2"
    @test only(markers(c)).concentration ≈ 400u"µg/mL"
    @test ismissing(lookup_entry(Construct,"pTEST1").parent)
end

@testset "Lineage" begin
    @test parent_strain(org"RMW_TEST2") == org"RMW_TEST1"
    @test parent_strain(org"SMU_UA159") === nothing
    @test lineage(org"RMW_TEST2") == [org"RMW_TEST2",org"RMW_TEST1",org"SMU_UA159"]
    @test genotype(org"RMW_TEST1") == "pTEST2: P23:mNeonGreen"
    @test_nowarn check_organism_registries()
end

@testset "Markers" begin
    ms = markers(org"RMW_TEST1")
    # a construct's markers come first, then the strain's own; markers are not inherited through the parent
    @test [(m.confers,m.location) for m in ms] == [("spectinomycin resistance","pTEST2"),("kanamycin resistance","chromosome")]
    @test constructs(org"RMW_TEST1") == [lookup_entry(Construct,"pTEST2")]
    @test isempty(markers(org"RMW_TEST2"))
    @test isempty(markers(org"SMU_UA159"))
end

@testset "Properties: taxon default, strain override, unknown stays missing" begin
    p = property(org"SMU_UA159",:growth_temperature) # from the taxon
    @test p isa Property && p.value ≈ 37u"°C" && p.source isa DocumentSource && ismissing(p.note)
    own = property(org"RMW_TEST1",:growth_temperature) # the strain overrides it
    @test own.value ≈ 30u"°C" && own.note == "temperature-sensitive replication"
    @test property(org"RMW_TEST1",:biosafety_level).value == 2 # inherited
    @test property(org"RMW_TEST1",:recombinant).value === true
    @test ismissing(property(org"SMU_UA159",:recombinant))
    @test ismissing(property(org"SSA_SK36",:growth_temperature)) # nothing is defaulted
    @test ismissing(property(org"SMU_UA159",:doubling_time))
    @test_throws ArgumentError property(org"SMU_UA159",:no_such_property)
    @test property(strain_entry(org"RMW_TEST1"),:growth_temperature) === own
    @test property(taxon(org"SMU_UA159"),:biosafety_level).value == 2
end

@testset "Loading errors name the file and field" begin
    bad(E,text) = try; fixture_entry(E,"bad_entry",text); nothing; catch e; e; end
    msg(e) = sprint(showerror,e)
    e = bad(Taxon,"scientific_name = \"X y\"\n[properties.not_a_property]\nvalue = 1\n[properties.not_a_property.source]\n$_org_source")
    @test e isa CHESSCore.RegistryLoadError && occursin("unknown property",msg(e))
    e = bad(Taxon,"scientific_name = \"X y\"\n[properties.recombinant]\nvalue = true\n[properties.recombinant.source]\n$_org_source")
    @test e isa CHESSCore.RegistryLoadError && occursin("applies to a strain",msg(e))
    e = bad(Taxon,"scientific_name = \"X y\"\n[properties.biosafety_level]\nvalue = 5\n[properties.biosafety_level.source]\n$_org_source")
    @test e isa CHESSCore.RegistryLoadError && occursin("1 to 4",msg(e))
    e = bad(Taxon,"scientific_name = \"X y\"\n[properties.growth_temperature]\nvalue = \"37 mL\"\n[properties.growth_temperature.source]\n$_org_source")
    @test e isa CHESSCore.RegistryLoadError && occursin("dimension",msg(e))
    e = bad(Taxon,"scientific_name = \"X y\"\n[properties.growth_temperature]\nvalue = \"37 °C\"\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("source",msg(e)) # a value without a source is an error
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"No_such_taxon\"\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("No_such_taxon",msg(e))
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Streptococcus_mutans\"\nconstructs = [\"no_such_construct\"]\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("no_such_construct",msg(e))
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Streptococcus_mutans\"\n[[alias]]\nkind = \"ATCC\"\nvalue = \"ATCC 700610\"\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("already identifies",msg(e)) # aliases are unique
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Streptococcus_mutans\"\n[[alias]]\nkind = \"lab\"\nvalue = \"SMU_UA159\"\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("already identifies",msg(e)) # nor may one equal another strain's name
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Streptococcus_mutans\"\n[[marker]]\nconfers = \"a\"\nlocation = \"pTEST2\"\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("neither",msg(e)) # a marker sits on the chromosome or a listed construct
    @test !haskey(registry(StrainEntry).entries,"bad_entry") && !haskey(registry(Taxon).entries,"bad_entry")
end

@testset "check_organism_registries finds dangling parents and loops" begin
    register!(StrainEntry("LOOP_A";taxon="Streptococcus_mutans",parent="LOOP_B"))
    register!(StrainEntry("LOOP_B";taxon="Streptococcus_mutans",parent="LOOP_A"))
    register!(StrainEntry("ORPHAN";taxon="Streptococcus_mutans",parent="not_registered_parent"))
    err = try; check_organism_registries(); nothing; catch e; e; end
    @test err isa ArgumentError && occursin("loops",err.msg) && occursin("not_registered_parent",err.msg)
    @test_throws ArgumentError lineage(Strain("LOOP_A"))
    delete!(registry(StrainEntry).entries,"LOOP_A"); delete!(registry(StrainEntry).entries,"LOOP_B"); delete!(registry(StrainEntry).entries,"ORPHAN")
    @test_nowarn check_organism_registries()
end

@testset "A culture holds strains" begin
    ua = org"SMU_UA159"; sk = org"SSA_SK36"
    c = 5u"OD*mL"*ua + 100u"mL"*TestChemOrg.water
    @test c isa Culture && organisms(c) == Dict(ua=>5u"OD*mL") && collect(keys(organisms(c))) == [ua]
    @test ua in c && !(sk in c)
    @test keytype(organisms(c)) === Strain
    @test c + 2u"OD*mL"*sk isa Culture
    @test Set(keys(organisms(c + 2u"OD*mL"*sk))) == Set([ua,sk])
    @test dict_to_stock(stock_to_dict(c;reagent_context=TestChemOrg);reagent_context=TestChemOrg) == c # strains round-trip by name
    @test stock_to_dict(c)["organisms"] |> keys |> collect == ["SMU_UA159"]
    out_solids,out_liquids,out_organisms = reagent_display(c)
    @test haskey(out_organisms,"Streptococcus mutans UA159") # tables use the display name
    w = Well(nothing,"w",Well1000000;stock=c)
    @test !is_sterile(w)
    @test CHESSCore.withdraw!(w,1u"OD*mL";class=Strain) isa Culture
end
