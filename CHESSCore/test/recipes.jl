# Recipe entries: files, scaling to a stock, final volumes, sub-recipes and template problems.
using CHESSCore: RecipeEntry, ReagentEntry, RegistryLoadError, load_entry, load_directory, register!, lookup_entry,
    recipe_stock, recipe_amounts, recipe_problems, recipe_volume
import CHESSCore

@testset "Recipe entries" begin
    rcp_error(text;name="rcp_entry") = chem_error(RecipeEntry,text;name)
    # made-up reagents the recipes name
    for (n,phase,extra) in (("rcpwater","liquid","density = \"1 g/mL\"\n"),("rcpsalt","solid","density = \"2 g/mL\"\n"),
                            ("rcpbuffer","solid","density = \"1 g/mL\"\n"),("rcpgas","gas",""))
        fx_reagent(n,"display_name = \"$n\"\nphase = \"$phase\"\n$extra\n[composition]\nopaque = true\nmolar_mass = \"100 g/mol\"\n")
    end
    function fx_recipe(name,text)
        mktempdir() do dir
            write(joinpath(dir,name*".toml"),text)
            register!(load_entry(RecipeEntry,joinpath(dir,name*".toml")))
        end
    end
    fx_recipe("rcp_saline","""
        [final_volume]
        diluent = "rcpwater"
        volume = "100 mL"
        [[ingredient]]
        reagent = "rcpsalt"
        amount = "9 g"
        """)
    saline = lookup_entry(RecipeEntry,"rcp_saline")

    @testset "final volume" begin
        @test recipe_volume(saline) == 100u"mL"
        st = recipe_stock(saline)
        # 9 g at 2 g/mL takes 4.5 mL, so the diluent makes up the rest; the dissolved solid adds nothing to the
        # volume of the solution, as in the bring_to_volume step
        @test CHESSCore.liquids(st)[reagent_value(CHESSCore,lookup_entry(ReagentEntry,"rcpwater"))] ≈ 95.5u"mL"
        # scaling by volume and by number of batches agree
        @test recipe_stock(saline,1u"L") ≈ recipe_stock(saline,10)
        @test recipe_amounts(saline,1u"L") == [(name = "rcpsalt",kind = :reagent,amount = 90.0u"g"),
                                               (name = "rcpwater",kind = :diluent,amount = 1000.0u"mL")]
        @test_throws ArgumentError recipe_stock(saline,0)
        @test_throws ArgumentError recipe_stock(saline,5u"g")
    end

    @testset "added amounts and sub-recipes" begin
        fx_recipe("rcp_plain","""
            [[ingredient]]
            reagent = "rcpwater"
            amount = "50 mL"
            [[ingredient]]
            reagent = "rcpbuffer"
            amount = "1 g"
            """)
        @test recipe_stock(lookup_entry(RecipeEntry,"rcp_plain")) == 50u"mL"*reagent_value(CHESSCore,lookup_entry(ReagentEntry,"rcpwater")) +
                                                                  1u"g"*reagent_value(CHESSCore,lookup_entry(ReagentEntry,"rcpbuffer"))
        # a recipe may refer to another that loads later; 10 mL of the 100 mL saline is a tenth of a batch
        fx_recipe("rcp_dilute","""
            [[ingredient]]
            recipe = "rcp_saline"
            amount = "10 mL"
            [[ingredient]]
            reagent = "rcpwater"
            amount = "90 mL"
            """)
        salt = reagent_value(CHESSCore,lookup_entry(ReagentEntry,"rcpsalt"))
        @test CHESSCore.solids(recipe_stock(lookup_entry(RecipeEntry,"rcp_dilute")))[salt] ≈ 0.9u"g"
    end

    @testset "file errors" begin
        @test chem_has(rcp_error("[[ingredient]]\nreagent = \"nope\"\namount = \"1 g\"\n"),"reagent","nope")
        @test chem_has(rcp_error("[[ingredient]]\nreagent = \"rcpsalt\"\namount = \"1 mL\"\n"),"amount","not a mass")
        @test chem_has(rcp_error("[[ingredient]]\nreagent = \"rcpsalt\"\nrecipe = \"x\"\namount = \"1 g\"\n"),"either a reagent or a recipe")
        @test chem_has(rcp_error("[[ingredient]]\nreagent = \"rcpgas\"\namount = \"1 g\"\n"),"gas")
        @test chem_has(rcp_error("[[ingredient]]\nreagent = \"rcpsalt\"\namount = \"0 g\"\n"),"more than zero")
        @test chem_has(rcp_error("description = \"none\"\n"),"ingredient")
        @test chem_has(rcp_error("[final_volume]\ndiluent = \"rcpsalt\"\nvolume = \"1 mL\"\n[[ingredient]]\nreagent = \"rcpbuffer\"\namount = \"1 g\"\n"),"diluent","not a liquid")
        @test chem_has(rcp_error("[final_volume]\ndiluent = \"rcpwater\"\nvolume = \"1 mL\"\n[[ingredient]]\nreagent = \"rcpwater\"\namount = \"1 mL\"\n"),"not also an ingredient")
        @test chem_has(rcp_error("[[ingredient]]\nreagent = \"rcpsalt\"\namount = \"1 g\"\n[[ingredient]]\nreagent = \"rcpsalt\"\namount = \"2 g\"\n"),"more than once")
        @test chem_has(rcp_error("[[ingredient]]\nreagent = \"rcpsalt\"\namount = \"1 g\"\n[[template]]\nstep = \"weigh_in\"\nbogus = 1\n"),"bogus")
        @test chem_has(rcp_error("[[ingredient]]\nrecipe = \"rcp_self\"\namount = \"1 mL\"\n";name = "rcp_self"),"rcp_self")
    end

    @testset "template problems" begin
        base = "[final_volume]\ndiluent = \"rcpwater\"\nvolume = \"100 mL\"\n[[ingredient]]\nreagent = \"rcpsalt\"\namount = \"9 g\"\n[[ingredient]]\nreagent = \"rcpbuffer\"\namount = \"1 g\"\n"
        mk(name,steps) = (fx_recipe(name,base*steps); lookup_entry(RecipeEntry,name))
        @test isempty(recipe_problems(saline))
        ok = mk("rcp_ok","[[template]]\nstep = \"make_solution\"\ningredients = [\"rcpsalt\",\"rcpbuffer\"]\nnote = \"Stir.\"\n")
        @test isempty(recipe_problems(ok)) && ok.template[1].note == "Stir."
        missed = mk("rcp_missed","[[template]]\nstep = \"weigh_in\"\ningredients = [\"rcpsalt\"]\n")
        @test recipe_problems(missed) == ["ingredient rcpbuffer is not added by any template step"]
        unknown = mk("rcp_unknown","[[template]]\nstep = \"weigh_in\"\ningredients = [\"rcpsalt\",\"rcpbuffer\",\"rcpnone\"]\n")
        @test recipe_problems(unknown) == ["template step 1 (weigh_in) names rcpnone, which is not an ingredient"]
        fx_recipe("rcp_nofinal","[[ingredient]]\nreagent = \"rcpsalt\"\namount = \"9 g\"\n[[template]]\nstep = \"make_solution\"\ningredients = [\"rcpsalt\"]\n")
        @test any(occursin("no final_volume",p) for p in recipe_problems(lookup_entry(RecipeEntry,"rcp_nofinal")))
        fx_recipe("rcp_volume","[[ingredient]]\nreagent = \"rcpwater\"\namount = \"9 mL\"\n[[template]]\nstep = \"weigh_in\"\ningredients = [\"rcpwater\"]\n")
        @test any(occursin("not a mass",p) for p in recipe_problems(lookup_entry(RecipeEntry,"rcp_volume")))
    end
end
