# Species and reagent entries: files, loader errors, compositions, products, the acid/base facet and identity.
using CHESSCore: SpeciesEntry, ReagentEntry, RegistryLoadError, load_entry, load_directory, register!, lookup_entry,
    species_value, reagent_value, reagent_chemistry, define_reagent!, register_acid_base_systems!, content_hash
using CHESSCore: Species, Solid, Liquid, Gas, Dissolution, by_mass, opaque, molecular_weight, dissolution, reagent_products,
    acid_base_system, pubchemid
import CHESSCore

chem_error(E,text;name="entry") = mktempdir() do dir
    write(joinpath(dir,name*".toml"),text)
    try
        load_entry(E,joinpath(dir,name*".toml"))
        return nothing
    catch e
        e isa RegistryLoadError || rethrow()
        return sprint(showerror,e)
    end
end
chem_has(s,parts...) = s !== nothing && all(p -> occursin(p,s),parts)

# A lab module binds the species of its library by label, as `@define_chemistry` does.
module FxChem using CHESSCore, Unitful end
function fx_species!(label,text)
    mktempdir() do dir
        write(joinpath(dir,label*".toml"),text)
        e = load_entry(SpeciesEntry,joinpath(dir,label*".toml"))
        register!(e)
        Core.eval(FxChem,:(const $(Symbol(label)) = $species_value($e)))
    end
end
function fx_reagent(name,text)
    mktempdir() do dir
        write(joinpath(dir,name*".toml"),text)
        e = load_entry(ReagentEntry,joinpath(dir,name*".toml"))
        register!(e)
        e
    end
end

@testset "Species and reagent entries" begin

@testset "Species files" begin
    fx_species!("FxNa⁺","display_name = \"FxNa+\"\ncharge = 1\nformula = \"Na\"\npubchemid = 923\n")
    s = FxChem.FxNa⁺
    @test s == Species("FxNa+",1,"Na") && pubchemid(s) == 923
    fx_species!("FxHeavy","display_name = \"FxHeavy\"\ncharge = 0\nmolar_mass = \"12.5 g/mol\"\n")
    @test molecular_weight(FxChem.FxHeavy) == 12.5u"g/mol"
    fx_species!("FxBlob","display_name = \"FxBlob\"\ncharge = -1\nopaque = true\nmolar_mass = \"100 g/mol\"\n")
    @test molecular_weight(FxChem.FxBlob) == 100u"g/mol"
    fx_species!("FxUnknownBlob","display_name = \"FxUnknownBlob\"\ncharge = 0\nopaque = true\n")
    @test ismissing(CHESSCore.pubchemid(FxChem.FxUnknownBlob))
    @test chem_has(chem_error(SpeciesEntry,"display_name = \"a\"\ncharge = 1\nbogus = 3\n"),"bogus","unknown field")
    @test chem_has(chem_error(SpeciesEntry,"display_name = \"a\"\nformula = \"H\"\n"),"charge")
    @test chem_has(chem_error(SpeciesEntry,"display_name = \"a\"\ncharge = \"x\"\nformula = \"H\"\n"),"charge")
    @test chem_has(chem_error(SpeciesEntry,"display_name = \"a\"\ncharge = 0\nformula = \"H\"\nmolar_mass = \"1 g/mol\"\n"),"formula","molar mass")
    @test chem_has(chem_error(SpeciesEntry,"display_name = \"a\"\ncharge = 0\nopaque = true\nformula = \"H\"\n"),"opaque")
    @test chem_has(chem_error(SpeciesEntry,"display_name = \"a\"\ncharge = 0\nformula = \"Xx9\"\n"),"formula")
end

@testset "Reagent compositions" begin
    # a formula, a stored molar mass, opaque, and unknown
    f = fx_reagent("fx_glucose","display_name = \"Fx Glucose\"\nphase = \"solid\"\ndensity = \"1.54 g/mL\"\n\n[composition]\nformula = \"C6H12O6\"\npubchemid = 5793\n")
    r = reagent_value(FxChem,f)
    @test r isa Solid && r.name == "Fx Glucose"
    @test molecular_weight(r) ≈ 180.156u"g/mol" atol=0.01u"g/mol"
    @test r.density == 1.54u"g/mL"
    m = reagent_value(FxChem,fx_reagent("fx_stored","display_name = \"Fx Stored\"\nphase = \"liquid\"\n\n[composition]\nmolar_mass = \"250.5 g/mol\"\n"))
    @test m isa Liquid && m.molecular_weight == 250.5u"g/mol" && ismissing(m.density)
    o = reagent_value(FxChem,fx_reagent("fx_broth","display_name = \"Fx Broth\"\nphase = \"solid\"\n\n[composition]\nopaque = true\n"))
    @test o isa Solid && ismissing(o.molecular_weight)
    u = reagent_value(FxChem,fx_reagent("fx_nothing","display_name = \"Fx Nothing\"\nphase = \"gas\"\n"))
    @test u isa Gas && ismissing(u.molecular_weight)

    # species with coefficients: the molar mass the species add up to is stored, the dissolution is the sum
    fx_species!("FxCl⁻","display_name = \"FxCl-\"\ncharge = -1\nformula = \"Cl\"\npubchemid = 312\n")
    salt = fx_reagent("fx_salt","display_name = \"Fx Salt\"\nphase = \"solid\"\n\n[composition]\nspecies = [\n  { name = \"FxNa⁺\", coefficient = 1 },\n  { name = \"FxCl⁻\", coefficient = 1 },\n]\n")
    r = reagent_value(FxChem,salt)
    @test molecular_weight(r) ≈ 58.44u"g/mol" atol=0.01u"g/mol"
    mw,d = reagent_chemistry(FxChem,salt)
    @test d == FxChem.FxNa⁺ + FxChem.FxCl⁻
    @test mw ≈ 58.44u"g/mol" atol=0.01u"g/mol"
    salt2 = fx_reagent("fx_salt2","display_name = \"Fx Salt2\"\nphase = \"solid\"\n\n[composition]\nspecies = [\n  { name = \"FxNa⁺\", coefficient = 2 },\n  { name = \"FxCl⁻\", coefficient = 0.5 },\n]\n")
    @test reagent_chemistry(FxChem,salt2)[2] == 2*FxChem.FxNa⁺ + 0.5*FxChem.FxCl⁻
    # store_molar_mass = false leaves the stored mass out; the species still give one
    bare = fx_reagent("fx_bare","display_name = \"Fx Bare\"\nphase = \"solid\"\n\n[composition]\nstore_molar_mass = false\nspecies = [{ name = \"FxNa⁺\", coefficient = 1 }]\n")
    @test ismissing(reagent_chemistry(FxChem,bare)[1]) && ismissing(reagent_value(FxChem,bare).molecular_weight)
    @test reagent_chemistry(FxChem,bare)[2] == Dissolution(Dict(FxChem.FxNa⁺ => 1.0))
    # a given molar mass is stored in place of the sum
    given = fx_reagent("fx_given","display_name = \"Fx Given\"\nphase = \"solid\"\n\n[composition]\nmolar_mass = \"500 g/mol\"\nspecies = [{ name = \"FxNa⁺\", coefficient = 1 }]\n")
    @test reagent_chemistry(FxChem,given)[1] == 500u"g/mol"

    # by_mass: coefficients are mass fractions
    mix = fx_reagent("fx_mix","display_name = \"Fx Mix\"\nphase = \"solid\"\n\n[composition]\nby_mass = true\nspecies = [\n  { name = \"FxNa⁺\", coefficient = 1 },\n  { name = \"FxCl⁻\", coefficient = 2 },\n]\n")
    @test reagent_chemistry(FxChem,mix)[2] == by_mass(FxChem.FxNa⁺ => 1.0,FxChem.FxCl⁻ => 2.0)
end

@testset "Reagent errors" begin
    base = "display_name = \"a\"\nphase = \"solid\"\n"
    @test chem_has(chem_error(ReagentEntry,base*"bogus = 1\n"),"bogus","unknown field")
    @test chem_has(chem_error(ReagentEntry,"display_name = \"a\"\n"),"phase")
    @test chem_has(chem_error(ReagentEntry,"display_name = \"a\"\nphase = \"plasma\"\n"),"phase","plasma","solid, liquid, gas")
    @test chem_has(chem_error(ReagentEntry,base*"density = \"-1 g/mL\"\n"),"density")
    @test chem_has(chem_error(ReagentEntry,base*"density = \"2 m\"\n"),"density")
    @test chem_has(chem_error(ReagentEntry,base*"[composition]\nformula = \"H2O\"\nopaque = true\n"),"at most one")
    @test chem_has(chem_error(ReagentEntry,base*"[composition]\nformula = \"H2O\"\nmolar_mass = \"18 g/mol\"\n"),"formula","molar mass")
    @test chem_has(chem_error(ReagentEntry,base*"[composition]\nby_mass = true\nformula = \"H2O\"\n"),"by_mass")
    @test chem_has(chem_error(ReagentEntry,base*"[composition]\nstore_molar_mass = false\nformula = \"H2O\"\n"),"store_molar_mass")
    @test chem_has(chem_error(ReagentEntry,base*"[composition]\nspecies = []\n"),"at least one")
    @test chem_has(chem_error(ReagentEntry,base*"[composition]\nspecies = [{ name = \"FxNa⁺\", coefficient = \"two\" }]\n"),"coefficient")
    @test chem_has(chem_error(ReagentEntry,base*"[composition]\nspecies = [{ name = \"FxNa⁺\" }]\n"),"coefficient")
    @test chem_has(chem_error(ReagentEntry,base*"[composition]\nspecies = [{ name = \"FxNa⁺\", coefficient = 1 }]\npubchemid = 5\n"),"PubChem")
    @test chem_has(chem_error(ReagentEntry,base*"[composition]\nspecies = [{ name = \"FxNowhere\", coefficient = 1 }]\n"),"FxNowhere","not registered")
    @test chem_has(chem_error(ReagentEntry,base*"[composition]\nspecies = [{ name = \"FxNa⁺\", coefficient = -1 }]\n"),"non-negative")
    @test chem_has(chem_error(ReagentEntry,base*"[composition]\nby_mass = true\nspecies = [{ name = \"FxNa⁺\", coefficient = 0 }]\n"),"mass fraction")
    @test chem_has(chem_error(ReagentEntry,base*"[[product]]\ncatalog_number = \"1\"\n"),"supplier")
    @test chem_has(chem_error(ReagentEntry,base*"[[product]]\nsupplier = \"S\"\nbogus = 1\n"),"bogus")
    # the facet: one pka per step, species that exist, @identity only for a single species
    ab(body) = base*"[composition]\nspecies = [{ name = \"FxNa⁺\", coefficient = 1 }]\n[acid_base]\n"*body
    @test chem_has(chem_error(ReagentEntry,ab("species = [\"@identity\"]\npka = []\n")),"at least two")
    @test chem_has(chem_error(ReagentEntry,ab("species = [\"@identity\", \"FxCl⁻\"]\npka = [1.0, 2.0]\n")),"one pka per step")
    @test chem_has(chem_error(ReagentEntry,ab("species = [\"@identity\", \"FxNowhere\"]\npka = [1.0]\n")),"FxNowhere")
    @test chem_has(chem_error(ReagentEntry,ab("species = [\"@identity\", \"FxCl⁻\"]\npka = [\"x\"]\n")),"pka")
    two = base*"[composition]\nspecies = [{ name = \"FxNa⁺\", coefficient = 1 }, { name = \"FxCl⁻\", coefficient = 1 }]\n[acid_base]\nspecies = [\"@identity\", \"FxCl⁻\"]\npka = [1.0]\n"
    @test chem_has(chem_error(ReagentEntry,two),"@identity","one species")
end

@testset "Products, the acid/base facet and identity" begin
    fx_species!("FxAcid","display_name = \"FxAcid\"\ncharge = 0\nformula = \"C2H4O2\"\n")
    fx_species!("FxBase","display_name = \"FxBase\"\ncharge = -1\nformula = \"C2H3O2\"\n")
    text = "display_name = \"Fx Acid\"\nphase = \"liquid\"\ndensity = \"1.05 g/mL\"\n\n[composition]\nspecies = [{ name = \"FxAcid\", coefficient = 1 }]\n\n" *
        "[[product]]\nsupplier = \"Gamma\"\ncatalog_number = \"A1\"\ngrade = \"ACS\"\n\n[[product]]\nsupplier = \"Delta\"\nproduct_name = \"Acid\"\n\n" *
        "[acid_base]\nspecies = [\"@identity\", \"FxBase\"]\npka = [4.76]\n"
    e = fx_reagent("fx_acid",text)
    @test length(e.products) == 2 && e.products[1].supplier == "Gamma" && e.products[1].grade == "ACS" && e.products[2].product_name == "Acid"
    @test e.acid_base.species == ["@identity","FxBase"] && e.acid_base.pka == [4.76]
    r = define_reagent!(FxChem,"fx_acid")
    Core.eval(FxChem,:(const fx_acid = $r))
    @test isempty(reagent_products(r)) # building the value records nothing
    CHESSCore.in_library(() -> CHESSCore._record_reagent!(FxChem,e,"fx_acid"),"FxChem")
    @test reagent_products(r) == e.products
    @test dissolution(r) == Dissolution(Dict(FxChem.FxAcid => 1.0))
    register_acid_base_systems!(FxChem)
    sys = acid_base_system(r)
    @test sys.species == [FxChem.FxAcid,FxChem.FxBase] && sys.pKa == [4.76]

    # a sibling that shares the system through the identity of another reagent
    fx_reagent("fx_acid_salt","display_name = \"Fx Acid Salt\"\nphase = \"solid\"\n\n[composition]\nspecies = [{ name = \"FxBase\", coefficient = 1 }, { name = \"FxNa⁺\", coefficient = 1 }]\n\n[acid_base]\nspecies = [\"@identity:fx_acid\", \"FxBase\"]\npka = [4.76]\n")
    s = define_reagent!(FxChem,"fx_acid_salt")
    CHESSCore.in_library(() -> CHESSCore._record_reagent!(FxChem,lookup_entry(ReagentEntry,"fx_acid_salt"),"fx_acid_salt"),"FxChem")
    Core.eval(FxChem,:(const fx_acid_salt = $s))
    register_acid_base_systems!(FxChem)
    @test acid_base_system(s) == acid_base_system(r)

    # identity: the phase and composition, not the display name's layout or the order of the file
    a = fx_reagent("fx_same_a","display_name = \"Fx Same\"\nphase = \"solid\"\n\n[composition]\nformula = \"H2O\"\n")
    b = fx_reagent("fx_same_b","display_name = \"Fx Same\"\nphase = \"solid\"\n\n[composition]\nformula = \"H2O\"\n")
    @test content_hash(a) == content_hash(fx_reagent("fx_same_a","phase = \"solid\"\ndisplay_name = \"Fx Same\"\n[composition]\nformula = \"H2O\"\n"))
    c = fx_reagent("fx_same_c","display_name = \"Fx Same\"\nphase = \"liquid\"\n\n[composition]\nformula = \"H2O\"\n")
    @test content_hash(a) != content_hash(c)
    @test content_hash(a) != content_hash(fx_reagent("fx_same_d","display_name = \"Fx Same\"\nphase = \"solid\"\n\n[composition]\nformula = \"H2O2\"\n"))
    # registering a name again with other content is an error; the same content is not
    @test_throws Exception register!(fx_reagent("fx_same_a","display_name = \"Fx Same\"\nphase = \"liquid\"\n"))
end

end

# A macro expands when its top-level statement is evaluated, so entries registered earlier in the same block are
# only visible to `species`/`reagent`; these are registered before the testset.
register!(SpeciesEntry("lk_ion","lk+",1,"Na",missing,false,missing))
register!(fx_reagent("lk_salt","display_name = \"Lk salt\"\nphase = \"solid\"\n\n[composition]\nspecies = [{ name = \"lk_ion\", coefficient = 1 }]\n"))

@testset "ChemistryLookup" begin
    # spc"" and rgt"" resolve through the registries, so a session entry is found
    @test spc"lk_ion" == species_value(lookup_entry(SpeciesEntry,"lk_ion"))
    @test spc"session/lk_ion" == spc"lk_ion"
    @test CHESSCore.species("lk_ion") == spc"lk_ion"
    @test rgt"lk_salt" == CHESSCore.reagent("lk_salt")
    @test rgt"lk_salt" isa Solid
    # inside one block, an entry registered in the block is found by the runtime forms only
    @test (register!(SpeciesEntry("lk_inner","lk2+",1,"K",missing,false,missing)); CHESSCore.species("lk_inner").charge == 1)
    # a data-file entry bound in a lab module gives that module's constant, by short name or library/name
    @test spc"H⁺" === H⁺
    @test spc"CHESSCore/H⁺" === H⁺
    @test spc"H+" === H⁺
    # session entries are visible to every context
    @test speciesparse("lk_ion";species_context=[CHESSCore]) == spc"lk_ion"
    # a name that is not registered anywhere is still an error that suggests close names
    @test_throws ArgumentError CHESSCore.reagent("lk_nonexistent")
    @test_throws CHESSCore.UnknownEntryError CHESSCore.reagent("nolib/water")
    # lab module constants defined without an entry are found as well
    @test rgt"water" == TestChemOrg.water
    @test CHESSCore.reagent("water") == TestChemOrg.water
end

@testset "Registering from code" begin
    na = add_species!("fn_Na⁺";display_name = "fnNa+",charge = 1,formula = "Na",pubchemid = 923)
    cl = add_species!("fn_Cl⁻";display_name = "fnCl-",charge = -1,formula = "Cl")
    @test na isa Species && charge(na) == 1 && pubchemid(na) == 923
    @test CHESSCore.species("fn_Na⁺") == na
    @test add_species!("fn_Na⁺";display_name = "fnNa+",charge = 1,formula = "Na",pubchemid = 923) == na # same definition
    @test_throws CHESSCore.DuplicateEntryError add_species!("fn_Na⁺";display_name = "fnNa+",charge = 1,formula = "K")
    @test_throws ArgumentError add_species!("fn_bad";formula = "Na",molar_mass = 22.99u"g/mol") # validated like a file
    @test_throws ArgumentError add_species!("fn_bad2";formula = "Notanelement99")

    salt = add_reagent!("fn_salt";phase = :solid,display_name = "fn salt",density = 2.16u"g/mL",species = ["fn_Na⁺" => 1,"fn_Cl⁻" => 1])
    @test salt isa Solid && salt == CHESSCore.reagent("fn_salt")
    @test dissolution(salt).products == Dict(na => 1.0,cl => 1.0)
    @test isapprox(ustrip(u"g/mol",molecular_weight(salt)),22.99+35.45;atol = 0.05)
    @test CHESSCore.chemprops[:fn_salt][2] == 2.16u"g/mL"
    glucose = add_reagent!("fn_glucose";phase = :solid,display_name = "fn D-glucose",formula = "C6H12O6",pubchemid = 5793)
    @test pubchemid(glucose) == 5793
    @test dissolution(glucose).products |> length == 1
    @test_throws ArgumentError add_reagent!("fn_r1";phase = :powder)
    @test_throws ArgumentError add_reagent!("fn_r2";phase = :solid,formula = "H2O",species = ["fn_Na⁺" => 1])
    @test_throws ArgumentError add_reagent!("fn_r3";phase = :solid,species = ["fn_Na⁺" => 1],pubchemid = 1)
    @test_throws ArgumentError add_reagent!("fn_r4";phase = :solid,species = ["no_such_species" => 1])
    @test_throws ArgumentError add_reagent!("fn_r5";phase = :solid,species = ["fn_Na⁺" => 1]) # charged: net charge is not zero

    # products add up across calls, with the reagent's own list
    p1 = add_product!("fn_glucose","Sigma-Aldrich";catalog_number = "G8270")
    p2 = add_product!("fn_glucose","Fisher";catalog_number = "D16")
    add_product!("fn_glucose","Fisher";catalog_number = "D16")
    @test Set(reagent_products(glucose)) == Set([p1,p2])
    @test_throws Exception add_product!("fn_unregistered","Sigma")

    # acid/base systems
    add_species!("fn_ac⁻";display_name = "fn acetate",charge = -1,formula = "C2H3O2")
    ac = add_reagent!("fn_acetic";phase = :liquid,display_name = "fn acetic acid",formula = "C2H4O2",
        acid_base = (species = ["@identity","fn_ac⁻"],pka = [4.76]))
    @test acid_base_system(ac) !== nothing
end
