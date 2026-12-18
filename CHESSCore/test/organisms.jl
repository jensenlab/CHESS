# Taxa, constructs and strains: the registry entries, the Strain value, lookup by name and alias, lineage,
# markers and property inheritance. The fixtures core_fixtures.jl registers (EAL_01, EBE_01 and their taxa)
# are used where a plain strain is enough; the strains below add a lineage, a construct and overrides.

const _org_source = "kind = \"document\"\ndocument = \"organism test\"\nrevision = \"2026\"\n"

# Selective agents are registered reagents. `orgagent` has an acid-base family of two species.
fixture_entry(SpeciesEntry,"OrgAgNeutral","display_name = \"OrgAgNeutral\"\ncharge = 0\nformula = \"C2H4O2\"\n")
fixture_entry(SpeciesEntry,"OrgAgAnion","display_name = \"OrgAgAnion\"\ncharge = -1\nformula = \"C2H3O2\"\n")
fixture_entry(ReagentEntry,"kanamycin","display_name = \"kanamycin\"\nphase = \"solid\"\n\n[composition]\nformula = \"C18H36N4O11\"\n")
fixture_entry(ReagentEntry,"spectinomycin","display_name = \"spectinomycin\"\nphase = \"solid\"\n\n[composition]\nformula = \"C14H24N2O7\"\n")
fixture_entry(ReagentEntry,"orgagent","""
display_name = "orgagent"
phase = "solid"
[composition]
species = [{ name = "OrgAgNeutral", coefficient = 1 }]
[acid_base]
species = ["@identity", "OrgAgAnion"]
pka = [4.0]
""")

fixture_entry(Taxon,"Examplococcus_gamma","""
scientific_name = "Examplococcus gamma"
[properties.selection.kanamycin]
value = "25 µg/mL"
[properties.selection.kanamycin.source]
$_org_source
""")
fixture_entry(Construct,"pTEST1","""
kind = "plasmid"
origin = "pTEST0"
host_range = "Gram-positive and Gram-negative"
""")
fixture_entry(Construct,"pTEST2","""
kind = "plasmid"
parent = "pTEST1"
sequence = "sequences/pTEST2.gb"
[[marker]]
kind = "resistance"
agent = "spectinomycin"
""")
fixture_entry(Construct,"pTEST3","""
kind = "plasmid"
[[alias]]
kind = "sheet"
value = "pTEST3 (Δcat)"
[[marker]]
kind = "auxotrophy"
agent = "orgagent"
""")
fixture_entry(StrainEntry,"LAB_TEST1","""
display_name = "EAL 01 pTEST2"
taxon = "Examplococcus_alpha"
parent = "EAL_01"
constructs = ["pTEST2"]
genotype = "pTEST2: P1:reporter"
creator = "TST"
[[alias]]
kind = "lab"
value = "LAB-T1"
[[marker]]
kind = "resistance"
agent = "kanamycin"
[[marker]]
kind = "sensitivity"
agent = "orgagent"
location = "chromosome"
[properties.selection.kanamycin]
value = "50 µg/mL"
[properties.selection.kanamycin.source]
$_org_source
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
fixture_entry(StrainEntry,"LAB_TEST3","""
display_name = "EGA 01 inherits"
taxon = "Examplococcus_gamma"
constructs = ["pTEST3 (Δcat)"]
""")
fixture_entry(StrainEntry,"LAB_TEST4","""
display_name = "EGA 01 overrides"
taxon = "Examplococcus_gamma"
[properties.selection.kanamycin]
value = "50 µg/mL"
[properties.selection.kanamycin.source]
$_org_source
""")
fixture_entry(StrainEntry,"LAB_TEST2","""
display_name = "EAL 01 deletion"
taxon = "Examplococcus_alpha"
parent = "LAB_TEST1"
genotype = "dgeneX"
""")

@testset "Strain value" begin
    s = org"EAL_01"
    @test s isa Strain && s isa StockComponent
    @test s == Strain("EAL_01") && hash(s) == hash(Strain("EAL_01"))
    @test sprint(show,s) == "EAL_01"
    @test name(s) == "Examplococcus alpha 01"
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
    @test org"EAL_01" == org"XCC 0001"
    @test orgparse(" (EAL_01) ") == org"EAL_01"
    @test orgparse("LAB-T1") == org"LAB_TEST1"
    @test find_strain("EBE_01") == org"EBE_01"
    err = try; find_strain("EAL_0"); nothing; catch e; e; end
    @test err isa ArgumentError && occursin("EAL_01",err.msg) # suggests the near miss
    @test_throws ArgumentError org"no_such_strain"
    @test [a.kind => a.value for a in aliases(org"EAL_01")] == ["XCC" => "XCC 0001"]
    # an unknown string becomes an unregistered strain, with a warning, when read from a string interface
    @test (@test_logs (:warn,r"not registered") string_to_component("made_up",Strain)) == Strain("made_up")
    @test string_to_component("EAL_01",Strain) == org"EAL_01"
    @test component_to_string(org"LAB_TEST1") == "LAB_TEST1"
    @test string_to_component(component_to_string(org"LAB_TEST1"),Strain) == org"LAB_TEST1"
end

@testset "Taxon and construct entries" begin
    t = taxon(org"EAL_01")
    @test t isa Taxon && t.scientific_name == "Examplococcus alpha" && t.ncbi_taxon_id == 999999001
    @test ismissing(t.gtdb_name)
    @test taxon(org"EBE_01").scientific_name == "Examplococcus beta"
    c = lookup_entry(Construct,"pTEST2")
    @test c.kind == "plasmid" && c.parent == "pTEST1" && c.sequence == "sequences/pTEST2.gb"
    @test only(markers(c)).location == "pTEST2"
    @test only(markers(c)).agent == "spectinomycin" && only(markers(c)).kind == "resistance"
    @test ismissing(lookup_entry(Construct,"pTEST1").parent)
end

@testset "Lineage" begin
    @test parent_strain(org"LAB_TEST2") == org"LAB_TEST1"
    @test parent_strain(org"EAL_01") === nothing
    @test lineage(org"LAB_TEST2") == [org"LAB_TEST2",org"LAB_TEST1",org"EAL_01"]
    @test genotype(org"LAB_TEST1") == "pTEST2: P1:reporter"
    @test_nowarn check_organism_registries()
end

@testset "Markers" begin
    ms = markers(org"LAB_TEST1")
    # a construct's markers come first, then the strain's own; markers are not inherited through the parent
    @test [(m.agent,m.kind) for m in ms] == [("spectinomycin","resistance"),("kanamycin","resistance"),("orgagent","sensitivity")]
    @test isequal([m.location for m in ms],["pTEST2",missing,"chromosome"]) # no location means unknown
    @test constructs(org"LAB_TEST1") == [lookup_entry(Construct,"pTEST2")]
    @test isempty(markers(org"LAB_TEST2"))
    @test isempty(markers(org"EAL_01"))
end

@testset "Agents and families" begin
    @test [s.name for s in agent_species(Marker("resistance","orgagent",missing))] == ["OrgAgNeutral","OrgAgAnion"] # the acid-base family
    @test [s.name for s in agent_species(Marker("resistance","kanamycin","chromosome"))] == ["kanamycin"] # a reagent's own species
    @test_throws CHESSCore.UnknownEntryError agent_species(Marker("resistance","no_such_reagent",missing))
    @test_throws ArgumentError Marker("resists","kanamycin",missing)
    @test_throws ArgumentError Marker("resistance"," ",missing)
end

@testset "Selection concentrations" begin
    @test selection(org"LAB_TEST1","kanamycin").value ≈ 50u"µg/mL"
    @test selection(org"LAB_TEST3","kanamycin").value ≈ 25u"µg/mL" # the taxon's
    @test selection(org"LAB_TEST4","kanamycin").value ≈ 50u"µg/mL" # the strain overrides it
    @test selection(org"LAB_TEST4","kanamycin").source isa DocumentSource
    @test ismissing(selection(org"EAL_01","kanamycin")) && ismissing(selection(Strain("not_registered"),"kanamycin"))
    @test property(org"LAB_TEST3",Symbol("selection.kanamycin")) === property(taxon(org"LAB_TEST3"),Symbol("selection.kanamycin"))
    @test_throws ArgumentError property(org"EAL_01",:selection) # needs an agent
end

@testset "Construct aliases" begin
    @test find_construct("pTEST3 (Δcat)") === find_construct("pTEST3") && find_construct("pTEST3").aliases == [Alias("sheet","pTEST3 (Δcat)")]
    @test_throws ArgumentError find_construct("no_such_construct")
    @test constructs(org"LAB_TEST3") == [find_construct("pTEST3")] # a strain may name a construct by alias
    @test only(markers(org"LAB_TEST3")).agent == "orgagent"
end

@testset "Properties: taxon default, strain override, unknown stays missing" begin
    p = property(org"EAL_01",:growth_temperature) # from the taxon
    @test p isa Property && p.value ≈ 37u"°C" && p.source isa DocumentSource && ismissing(p.note)
    own = property(org"LAB_TEST1",:growth_temperature) # the strain overrides it
    @test own.value ≈ 30u"°C" && own.note == "temperature-sensitive replication"
    @test property(org"LAB_TEST1",:biosafety_level).value == 2 # inherited
    @test property(org"LAB_TEST1",:recombinant).value === true
    @test ismissing(property(org"EAL_01",:recombinant))
    @test ismissing(property(org"EBE_01",:growth_temperature)) # nothing is defaulted
    @test ismissing(property(org"EAL_01",:doubling_time))
    @test_throws ArgumentError property(org"EAL_01",:no_such_property)
    @test property(strain_entry(org"LAB_TEST1"),:growth_temperature) === own
    @test property(taxon(org"EAL_01"),:biosafety_level).value == 2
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
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Examplococcus_alpha\"\nconstructs = [\"no_such_construct\"]\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("no_such_construct",msg(e))
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Examplococcus_alpha\"\n[[alias]]\nkind = \"XCC\"\nvalue = \"XCC 0001\"\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("already identifies",msg(e)) # aliases are unique
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Examplococcus_alpha\"\n[[alias]]\nkind = \"lab\"\nvalue = \"EAL_01\"\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("already identifies",msg(e)) # nor may one equal another strain's name
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Examplococcus_alpha\"\n[[marker]]\nkind = \"resistance\"\nagent = \"kanamycin\"\nlocation = \"pTEST2\"\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("neither",msg(e)) # a marker sits on the chromosome or a listed construct
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Examplococcus_alpha\"\n[[marker]]\nkind = \"resists\"\nagent = \"kanamycin\"\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("unknown marker kind",msg(e))
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Examplococcus_alpha\"\n[[marker]]\nkind = \"resistance\"\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("agent",msg(e))
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Examplococcus_alpha\"\n[[marker]]\nconfers = \"kanamycin resistance\"\n")
    @test e isa CHESSCore.RegistryLoadError # the old fields are gone
    e = bad(StrainEntry,"display_name = \"x\"\ntaxon = \"Examplococcus_alpha\"\nconstructs = [\"pTEST3 (Δcat)\"]\n[[marker]]\nkind = \"resistance\"\nagent = \"kanamycin\"\nlocation = \"pTEST3 (Δcat)\"\n")
    @test e === nothing # a marker may be located by a construct's alias
    delete!(registry(StrainEntry).entries,"bad_entry")
    e = bad(Construct,"kind = \"plasmid\"\n[[alias]]\nkind = \"sheet\"\nvalue = \"pTEST3 (Δcat)\"\n")
    @test e isa CHESSCore.RegistryLoadError && occursin("already identifies",msg(e)) # construct aliases are unique
    e = bad(Taxon,"scientific_name = \"X y\"\n[properties.selection.kanamycin]\nvalue = \"37 mL\"\n[properties.selection.kanamycin.source]\n$_org_source")
    @test e isa CHESSCore.RegistryLoadError && occursin("dimension",msg(e)) # a concentration is a mass concentration
    @test !haskey(registry(StrainEntry).entries,"bad_entry") && !haskey(registry(Taxon).entries,"bad_entry")
end

@testset "check_organism_registries finds dangling parents and loops" begin
    register!(StrainEntry("LOOP_A";taxon="Examplococcus_alpha",parent="LOOP_B"))
    register!(StrainEntry("LOOP_B";taxon="Examplococcus_alpha",parent="LOOP_A"))
    register!(StrainEntry("ORPHAN";taxon="Examplococcus_alpha",parent="not_registered_parent"))
    err = try; check_organism_registries(); nothing; catch e; e; end
    @test err isa ArgumentError && occursin("loops",err.msg) && occursin("not_registered_parent",err.msg)
    register!(StrainEntry("BADAGENT";taxon="Examplococcus_alpha",markers=[Marker("resistance","no_such_reagent",missing)]))
    register!(Taxon("BADSEL";properties=Dict(Symbol("selection.no_such_agent") => Property(1u"g/L",EstimateSource("test")))))
    err = try; check_organism_registries(); nothing; catch e; e; end
    @test err isa ArgumentError && occursin("no_such_reagent",err.msg) && occursin("no_such_agent",err.msg)
    delete!(registry(StrainEntry).entries,"BADAGENT"); delete!(registry(Taxon).entries,"BADSEL")
    @test_throws ArgumentError lineage(Strain("LOOP_A"))
    delete!(registry(StrainEntry).entries,"LOOP_A"); delete!(registry(StrainEntry).entries,"LOOP_B"); delete!(registry(StrainEntry).entries,"ORPHAN")
    @test_nowarn check_organism_registries()
end

@testset "A culture holds strains" begin
    ua = org"EAL_01"; sk = org"EBE_01"
    c = 5u"OD*mL"*ua + 100u"mL"*TestChemOrg.water
    @test c isa Culture && organisms(c) == Dict(ua=>5u"OD*mL") && collect(keys(organisms(c))) == [ua]
    @test ua in c && !(sk in c)
    @test keytype(organisms(c)) === Strain
    @test c + 2u"OD*mL"*sk isa Culture
    @test Set(keys(organisms(c + 2u"OD*mL"*sk))) == Set([ua,sk])
    @test dict_to_stock(stock_to_dict(c;reagent_context=TestChemOrg);reagent_context=TestChemOrg) == c # strains round-trip by name
    @test stock_to_dict(c)["organisms"] |> keys |> collect == ["EAL_01"]
    out_solids,out_liquids,out_organisms = reagent_display(c)
    @test haskey(out_organisms,"Examplococcus alpha 01") # tables use the display name
    w = Well(nothing,"w",Well1000000;stock=c)
    @test !is_sterile(w)
    @test CHESSCore.withdraw!(w,1u"OD*mL";class=Strain) isa Culture
end
