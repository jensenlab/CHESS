using CHESSCore, Test, Unitful

const pf = CHESSCore.parse_formula
const fm = CHESSCore.formula_mass

@testset "parse_formula: element counts" begin
    @test pf("C6H12O6") == Dict(:C=>6,:H=>12,:O=>6)
    @test pf("H2O") == Dict(:H=>2,:O=>1)
    @test pf("NaCl") == Dict(:Na=>1,:Cl=>1)
    @test pf("Fe") == Dict(:Fe=>1)
    @test pf("C12H22O11") == Dict(:C=>12,:H=>22,:O=>11)
    @test pf("H12C6O6") == pf("C6H12O6") # order does not matter
    @test pf("CH3COOH") == Dict(:C=>2,:H=>4,:O=>2) # repeated elements are summed
    @test pf("CO") == Dict(:C=>1,:O=>1) # carbon monoxide
    @test pf("Co") == Dict(:Co=>1) # cobalt
end

@testset "parse_formula: groups" begin
    @test pf("Fe(OH)3") == Dict(:Fe=>1,:O=>3,:H=>3)
    @test pf("Ca3(PO4)2") == Dict(:Ca=>3,:P=>2,:O=>8)
    @test pf("(NH4)2SO4") == Dict(:N=>2,:H=>8,:S=>1,:O=>4)
    @test pf("K4[Fe(CN)6]") == Dict(:K=>4,:Fe=>1,:C=>6,:N=>6)
    @test pf("Mg(OH)2") == Dict(:Mg=>1,:O=>2,:H=>2)
    @test pf("((CH3)3C)2O") == Dict(:C=>8,:H=>18,:O=>1) # nested groups
end

@testset "parse_formula: hydrates" begin
    expected = Dict(:Fe=>1,:S=>1,:O=>11,:H=>14)
    @test pf("FeSO4·7H2O") == expected
    @test pf("FeSO4.7H2O") == expected # ASCII separator
    @test pf("2NaOH·H2O") == Dict(:Na=>2,:O=>3,:H=>4) # leading coefficient on the first part
    @test pf("CaSO4·2H2O") == Dict(:Ca=>1,:S=>1,:O=>6,:H=>4)
    @test pf("MgSO4.7H2O") == Dict(:Mg=>1,:S=>1,:O=>11,:H=>14)
    @test pf("CuSO4·5H2O·H2O") == Dict(:Cu=>1,:S=>1,:O=>10,:H=>12) # more than two parts
end

@testset "parse_formula: errors" begin
    @test_throws ArgumentError pf("")
    @test_throws ArgumentError pf("Xx")
    @test_throws ArgumentError pf("Uue") # element 119 placeholder is not accepted
    @test_throws ArgumentError pf("nacl") # lowercase start
    @test_throws ArgumentError pf("Fe(OH")
    @test_throws ArgumentError pf("FeOH)3")
    @test_throws ArgumentError pf("K4[Fe(CN)6)") # mismatched bracket kinds
    @test_throws ArgumentError pf("()")
    @test_throws ArgumentError pf("C0H4") # zero count
    @test_throws ArgumentError pf("C6H12O6 ") # whitespace
    @test_throws ArgumentError pf("FeSO4 · 7H2O")
    @test_throws ArgumentError pf("FeSO4·") # empty hydrate part
    @test_throws ArgumentError pf("Na+") # charge
    @test_throws ArgumentError pf("SO4^2-")
    @test_throws ArgumentError pf("SO4²⁻")
    @test_throws ArgumentError pf("CaSO4·0.5H2O") # fractional coefficient
    @test_throws ArgumentError pf("½H2O")
    # isotopes: reserved notation and D/T are rejected with an explanatory message
    @test_throws ArgumentError pf("[13C]6H12O6")
    @test_throws ArgumentError pf("[2H]2O")
    err = try pf("[13C]6H12O6") catch e e end
    @test occursin("isotope",err.msg)
    err = try pf("D2O") catch e e end
    @test occursin("isotope",err.msg)
    err = try pf("Na+") catch e e end
    @test occursin("charge",err.msg)
end

@testset "formula_mass" begin
    @test fm("H2O") ≈ 18.015u"g/mol" atol=0.001u"g/mol"
    @test fm("NaCl") ≈ 58.44u"g/mol" atol=0.01u"g/mol"
    @test fm("C6H12O6") ≈ 180.156u"g/mol" atol=0.01u"g/mol"
    @test fm("Fe") ≈ 55.845u"g/mol" atol=0.001u"g/mol"
    @test fm("FeSO4·7H2O") ≈ 278.01u"g/mol" atol=0.02u"g/mol"
    @test fm(Dict(:Na=>1,:Cl=>1)) == fm("NaCl")
    @test unit(fm("H2O")) == u"g/mol"
    @test_throws ArgumentError fm(Dict{Symbol,Int}())
    @test_throws ArgumentError fm(Dict(:Xx=>1))
end

@testset "Species with elemental formulas" begin
    glucose_sp = Species("D-glucose",0,"C6H12O6")
    @test molecular_weight(glucose_sp) ≈ 180.156u"g/mol" atol=0.01u"g/mol"
    @test CHESSCore.formula(glucose_sp) == Dict(:C=>6,:H=>12,:O=>6)
    @test charge(glucose_sp) == 0
    @test Species("D-glucose","C6H12O6") == glucose_sp # neutral shorthand

    # a species with a stored molecular weight has no formula
    legacy = Species("legacy",1,100.0u"g/mol")
    @test molecular_weight(legacy) == 100.0u"g/mol"
    @test ismissing(CHESSCore.formula(legacy))
    @test ismissing(molecular_weight(Species("unknown",1,missing)))

    # equality: name, charge, and formula (element order does not matter)
    @test Species("x",0,"C6H12O6") == Species("x",0,"H12C6O6")
    @test hash(Species("x",0,"C6H12O6")) == hash(Species("x",0,"H12C6O6"))
    @test Species("x",0,"C6H12O6") != Species("x",0,"C6H12O5") # same name, different formula
    @test Species("x",0,"C6H12O6") != Species("x",1,"C6H12O6")
    @test Species("x",0,"C6H12O6") != Species("y",0,"C6H12O6")
    @test Species("glucose",0,"C6H12O6") != Species("fructose",0,"C6H12O6") # isomers are separate species

    # a species takes a formula or a stored weight, not both, and a formula must be non-empty
    @test_throws ArgumentError Species("x",0,Dict(:C=>1),1.0u"g/mol")
    @test_throws ArgumentError Species("x",0,Dict{Symbol,Int}(),missing)
    @test_throws ArgumentError Species("x",0,"Xx")
    @test_throws ArgumentError Species("x",0,"Na+")

    # the canonical proton and hydroxide carry derived molecular weights
    @test molecular_weight(H⁺) ≈ 1.008u"g/mol" atol=0.001u"g/mol"
    @test molecular_weight(OH⁻) ≈ 17.007u"g/mol" atol=0.001u"g/mol"
end

@testset "add_species!" begin
    const global TestFormulaNa⁺ = add_species!("TestFormulaNa⁺"; display_name = "Na+", charge = 1, formula = "Na")
    const global TestFormulaGlucose = add_species!("TestFormulaGlucose"; display_name = "D-glucose", formula = "C6H12O6")
    const global TestLegacyIon = add_species!("TestLegacyIon"; display_name = "legacy ion", charge = 1, molar_mass = 123.0u"g/mol")
    @test molecular_weight(TestFormulaNa⁺) ≈ 22.99u"g/mol" atol=0.01u"g/mol"
    @test TestFormulaGlucose == Species("D-glucose",0,"C6H12O6")
    @test molecular_weight(TestLegacyIon) == 123.0u"g/mol"
end

@testset "formula_string: canonical Hill order" begin
    fs = CHESSCore.formula_string
    @test fs(pf("C6H12O6")) == "C6H12O6"
    @test fs(pf("H12C6O6")) == "C6H12O6"
    @test fs(pf("NaCl")) == "ClNa" # no carbon: alphabetical
    @test fs(pf("H2O")) == "H2O"
    @test fs(pf("CH3COOH")) == "C2H4O2"
    @test fs(pf("FeSO4·7H2O")) == "FeH14O11S"
    @test fs(pf("C2H5Br")) == "C2H5Br"
    @test fs(Dict(:C=>1,:Br=>1)) == "CBr" # no hydrogen: carbon then alphabetical
    # round trip: parsing the string gives back the same counts
    for f in ("C6H12O6","K4[Fe(CN)6]","Ca3(PO4)2","FeSO4·7H2O","H2O")
        @test pf(fs(pf(f))) == pf(f)
    end
    @test_throws ArgumentError fs(Dict{Symbol,Int}())
end

@testset "add_reagent! chemistry" begin
    # a formula string: identity species with that formula, molecular weight derived
    const global TestGlucose = add_reagent!("TestGlucose"; phase = :solid, display_name = "D-glucose", formula = "C6H12O6", density = 1.2u"g/mL", pubchemid = 5793)
    @test molecular_weight(TestGlucose) ≈ 180.156u"g/mol" atol=0.01u"g/mol"
    d = CHESSCore.dissolution(TestGlucose)
    @test d == Dissolution(Dict(Species("D-glucose",0,"C6H12O6")=>1))
    @test CHESSCore.dissolutions[TestGlucose] == d
    @test TestGlucose.molecular_weight ≈ molecular_weight(TestGlucose) # stored weight is the derived one
    @test pubchemid(TestGlucose) == 5793
    # the ID is kept on the reagent's species, not on the reagent
    @test pubchemid(only(keys(d.products))) == 5793
    @test !hasfield(typeof(TestGlucose),:pubchemid)

    # a dissolution expression
    const global TestFe³⁺ = add_species!("TestFe³⁺"; display_name = "Fe3+", charge = 3, formula = "Fe")
    const global TestCl⁻ = add_species!("TestCl⁻"; display_name = "Cl-", charge = -1, formula = "Cl")
    const global TestIronChloride = add_reagent!("TestIronChloride"; phase = :solid, display_name = "iron chloride", species = (TestFe³⁺ + 3*TestCl⁻), density = 2.8u"g/mL")
    @test molecular_weight(TestIronChloride) ≈ 162.2u"g/mol" atol=0.1u"g/mol"
    @test CHESSCore.dissolution(TestIronChloride).products == Dict(TestFe³⁺=>1,TestCl⁻=>3)
    # a reagent made of several species has no single ID
    @test ismissing(pubchemid(TestIronChloride))
    # a dissolution takes its IDs from its species, so a reagent-level ID is an error
    @test_throws ArgumentError add_reagent!("TestIronChlorideId"; phase = :solid, display_name = "iron chloride with an ID", species = (TestFe³⁺ + 3*TestCl⁻), density = 2.8u"g/mL", pubchemid = 24380)
    # a dissolution of one species has that species' ID
    const global TestPcSpecies = add_species!("TestPcSpecies"; display_name = "pc one species", formula = "H2O", pubchemid = 962)
    const global TestSingleDissolution = add_reagent!("TestSingleDissolution"; phase = :liquid, display_name = "single dissolution", species = (1*TestPcSpecies), density = 1.0u"g/mL")
    @test pubchemid(TestSingleDissolution) == 962

    # the legacy forms: a stored molecular weight, and missing
    const global TestLegacyReagent = add_reagent!("TestLegacyReagent"; phase = :solid, display_name = "legacy reagent", molar_mass = 100.0u"g/mol", density = 1.0u"g/mL", pubchemid = 4242)
    @test pubchemid(TestLegacyReagent) == 4242
    @test molecular_weight(TestLegacyReagent) == 100.0u"g/mol"
    @test ismissing(CHESSCore.formula(only(keys(CHESSCore.dissolution(TestLegacyReagent).products))))
    const global TestUnknownReagent = add_reagent!("TestUnknownReagent"; phase = :solid, display_name = "unknown reagent")
    @test ismissing(molecular_weight(TestUnknownReagent))
    @test ismissing(CHESSCore.formula(only(keys(CHESSCore.dissolution(TestUnknownReagent).products))))

    # opaque: no molecular weight, a species flagged as intentionally undescribed
    const global TestYeastExtract = add_reagent!("TestYeastExtract"; phase = :solid, display_name = "yeast extract", opaque = true, density = 1.0u"g/mL")
    const global TestOpaqueId = add_reagent!("TestOpaqueId"; phase = :solid, display_name = "opaque with an ID", opaque = true, molar_mass = 100.0u"g/mol", pubchemid = 777)
    @test pubchemid(TestOpaqueId) == 777
    @test ismissing(pubchemid(TestYeastExtract))
    @test ismissing(molecular_weight(TestYeastExtract))
    spc_opaque = only(keys(CHESSCore.dissolution(TestYeastExtract).products))
    @test CHESSCore.is_opaque(spc_opaque)
    @test !CHESSCore.is_opaque(only(keys(CHESSCore.dissolution(TestUnknownReagent).products)))
    @test ismissing(molecular_weight(spc_opaque))
    # an opaque reagent contributes no moles to a composition
    @test isempty(composition(5u"g"*TestYeastExtract).amounts)

    # an invalid formula string is rejected when the reagent is defined
    @test_throws ArgumentError add_reagent!("TestBadFormula"; phase = :solid, display_name = "bad", formula = "Xx2")
    @test !CHESSCore.has_entry(CHESSCore.ReagentEntry,"TestBadFormula") # a reagent that does not build is not registered
end

@testset "opaque species" begin
    o = Species("undefined mixture",0,CHESSCore.opaque)
    @test CHESSCore.is_opaque(o)
    @test CHESSCore.formula(o) === CHESSCore.opaque
    @test ismissing(molecular_weight(o))
    @test o == Species("undefined mixture",0,CHESSCore.opaque)
    @test o != Species("undefined mixture",0,missing)
    @test hash(o) == hash(Species("undefined mixture",0,CHESSCore.opaque))
    @test_throws ArgumentError Species("x",0,CHESSCore.opaque,1.0u"g/mol")
    const global TestOpaqueSpecies = add_species!("TestOpaqueSpecies"; display_name = "opaque species", opaque = true)
    @test CHESSCore.is_opaque(TestOpaqueSpecies)
end

@testset "set_dissolution! requires a neutral reagent" begin
    na = Species("Na+",1,"Na")
    cl = Species("Cl-",-1,"Cl")
    so4 = Species("SO4 2-",-2,"SO4")
    salt = Solid("charge_check_salt",missing,missing)
    @test_throws ArgumentError set_dissolution!(salt,Dissolution(Dict(na=>1)))
    @test_throws ArgumentError set_dissolution!(salt,Dissolution(Dict(na=>1,cl=>2)))
    @test !haskey(dissolutions,salt)
    @test set_dissolution!(salt,Dissolution(Dict(na=>1,cl=>1))) === nothing
    @test haskey(dissolutions,salt)
    @test set_dissolution!(salt,Dissolution(Dict(na=>2,so4=>1))) === nothing
end

@testset "atoms" begin
    const global AtomWater = add_reagent!("AtomWater"; phase = :liquid, display_name = "atom water", formula = "H2O", density = 1.0u"g/mL")
    const global AtomGlucose = add_reagent!("AtomGlucose"; phase = :solid, display_name = "atom glucose", formula = "C6H12O6", density = 1.2u"g/mL")
    const global AtomFe³⁺ = add_species!("AtomFe³⁺"; display_name = "Fe3+", charge = 3, formula = "Fe")
    const global AtomCl⁻ = add_species!("AtomCl⁻"; display_name = "Cl-", charge = -1, formula = "Cl")
    const global AtomIronChloride = add_reagent!("AtomIronChloride"; phase = :solid, display_name = "atom iron chloride", species = (AtomFe³⁺ + 3*AtomCl⁻), density = 2.8u"g/mL")
    const global AtomFe²⁺ = add_species!("AtomFe²⁺"; display_name = "Fe2+", charge = 2, formula = "Fe")
    const global AtomSO4²⁻ = add_species!("AtomSO4²⁻"; display_name = "SO4 2-", charge = -2, formula = "SO4")
    const global AtomH2O = add_species!("AtomH2O"; display_name = "H2O", formula = "H2O")
    const global AtomHydrate = add_reagent!("AtomHydrate"; phase = :solid, display_name = "atom hydrate", species = (AtomFe²⁺ + AtomSO4²⁻ + 7*AtomH2O), density = 1.9u"g/mL")
    const global AtomLegacy = add_reagent!("AtomLegacy"; phase = :solid, display_name = "atom legacy", molar_mass = 100.0u"g/mol", density = 1.0u"g/mL")
    const global AtomUnknown = add_reagent!("AtomUnknown"; phase = :solid, display_name = "atom unknown")
    const global AtomOpaque = add_reagent!("AtomOpaque"; phase = :solid, display_name = "atom opaque", opaque = true, density = 1.0u"g/mL")
    const global AtomNoDensity = add_reagent!("AtomNoDensity"; phase = :liquid, display_name = "atom no density", formula = "C2H6O")

    # water: 1 mol of H2O is 2 mol H and 1 mol O
    water_stock = (molecular_weight(AtomWater)/1.0u"g/mL")*1u"mol" * AtomWater
    a = atoms(water_stock)
    @test a[:H] ≈ 2u"mol" && a[:O] ≈ 1u"mol" && length(a) == 2
    @test atoms(water_stock,:H) ≈ 2u"mol"
    @test atoms(water_stock,:Fe) == 0u"mol" # an element that is absent
    @test unit(atoms(water_stock,:H)) == u"mol"

    # several reagents sum, and a dissolution counts each product's atoms times its coefficient
    mixed = 0.5u"mol"*AtomGlucose + 0.1u"mol"*AtomIronChloride
    a = atoms(mixed)
    @test a[:C] ≈ 3u"mol" && a[:H] ≈ 6u"mol" && a[:O] ≈ 3u"mol"
    @test a[:Fe] ≈ 0.1u"mol" && a[:Cl] ≈ 0.3u"mol"

    # hydrate water is counted
    hydrate = atoms(1u"mol"*AtomHydrate)
    @test hydrate[:Fe] ≈ 1u"mol" && hydrate[:S] ≈ 1u"mol" && hydrate[:O] ≈ 11u"mol" && hydrate[:H] ≈ 14u"mol"

    # a Composition gives the same counts as the Stock it came from
    @test atoms(composition(mixed)) == atoms(mixed)
    @test atoms(composition(mixed),:Fe) ≈ 0.1u"mol"

    # the number of atoms
    @test uconvert(Unitful.NoUnits,atoms(1u"mol"*AtomIronChloride,:Fe) * Unitful.Na) ≈ 6.02214076e23

    # no warning when every reagent has a formula
    @test_logs atoms(mixed)

    # a reagent with no registered formula leaves a lower bound and warns once
    with_legacy = mixed + 5u"g"*AtomLegacy
    a2 = @test_logs (:warn,r"lower bound.*atom legacy") atoms(with_legacy)
    @test a2[:C] ≈ 3u"mol" # unchanged: the legacy reagent contributes nothing
    @test_logs (:warn,r"lower bound.*atom unknown") atoms(mixed + 5u"g"*AtomUnknown)
    @test_logs (:warn,r"2 reagents") atoms(mixed + 5u"g"*AtomLegacy + 5u"g"*AtomUnknown)
    # an amount that cannot be computed (a liquid without a density) is also a gap
    @test_logs (:warn,r"atom no density") atoms(mixed + 5u"mL"*AtomNoDensity)
    @test_logs (:warn,r"lower bound") atoms(with_legacy,:C)

    # an opaque reagent contributes nothing and does not warn
    @test_logs atoms(mixed + 5u"g"*AtomOpaque)
    @test atoms(mixed + 5u"g"*AtomOpaque) == atoms(mixed)
    @test_logs atoms(composition(mixed + 5u"g"*AtomOpaque))

    # an unknown element symbol is an error
    @test_throws ArgumentError atoms(mixed,:Xx)
    @test_throws ArgumentError atoms(mixed,:fe)
end

@testset "opaque with an average molecular weight" begin
    o = CHESSCore.opaque(1415.6u"g/mol")
    @test o isa CHESSCore.OpaqueFormula
    @test o.molecular_weight == 1415.6u"g/mol"
    @test o == CHESSCore.opaque(1.4156u"kg/mol") && hash(o) == hash(CHESSCore.opaque(1.4156u"kg/mol"))
    @test o != CHESSCore.opaque && CHESSCore.opaque == CHESSCore.opaque
    @test sprint(show,CHESSCore.opaque) == "opaque"
    @test occursin("opaque(",sprint(show,o))

    s = Species("mixture",0,o)
    @test CHESSCore.is_opaque(s)
    @test molecular_weight(s) == 1415.6u"g/mol"
    @test s != Species("mixture",0,CHESSCore.opaque)
    @test_throws ArgumentError Species("x",0,o,1.0u"g/mol") # still one description only

    const global TestOpaqueWithMass = add_reagent!("TestOpaqueWithMass"; phase = :solid, display_name = "opaque with mass", opaque = true, molar_mass = 1415.6u"g/mol")
    @test molecular_weight(TestOpaqueWithMass) == 1415.6u"g/mol"
    @test CHESSCore.is_opaque(only(keys(CHESSCore.dissolution(TestOpaqueWithMass).products)))
    const global TestOpaqueSpeciesWithMass = add_species!("TestOpaqueSpeciesWithMass"; display_name = "opaque species with mass", opaque = true, molar_mass = 200.0u"g/mol")
    @test molecular_weight(TestOpaqueSpeciesWithMass) == 200.0u"g/mol"

    # moles are tracked, so concentrations work, but the atoms are not counted and nothing warns
    stock = 1415.6u"g"*TestOpaqueWithMass
    @test molar_amount(composition(stock),only(keys(CHESSCore.dissolution(TestOpaqueWithMass).products))) ≈ 1u"mol"
    @test_logs atoms(stock)
    @test isempty(atoms(stock))
end
