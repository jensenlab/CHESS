# Protocols generated from stock recipes: scaling, templates, validation and compiling against roles.
using CHESSCore: RecipeEntry, RecipeIngredient, FinalVolume, TemplateStep, recipe_problems

@testset "Protocols from recipes" begin
    reagent(n,q) = RecipeIngredient(:reagent,n,q)
    saline = RecipeEntry("rp_saline",missing,[reagent("stsalt",9u"g"),reagent("stbuffer",1u"g")],FinalVolume("stwater",100u"mL"),TemplateStep[])
    types(p) = [s.type for s in p.steps]

    @testset "without a template" begin
        p = recipe_protocol(saline,1u"L")
        @test types(p) == ["weigh_in","weigh_in","bring_to_volume"]
        @test p.steps[1].params == Dict{String,Any}("source" => "stsalt","destination" => "vessel","mass" => "90.0 g")
        @test p.steps[3].params["volume"] == "1000.0 mL" && p.steps[3].params["diluent"] == "stwater"
        @test [r.name for r in p.roles] == ["vessel","stsalt","stbuffer","stwater"]
        @test p.name == "make_rp_saline" && isempty(validate_protocol(p).items)
        # a number of batches gives the same protocol
        @test recipe_protocol(saline,10).steps == p.steps
        # added amounts only: a volume goes in with transfer, and there is no bring_to_volume
        plain = RecipeEntry("rp_plain",missing,[reagent("stwater",50u"mL"),reagent("stsalt",1u"g")],missing,TemplateStep[])
        q = recipe_protocol(plain,2)
        @test types(q) == ["transfer","weigh_in"] && q.steps[1].params["quantity"] == "100.0 mL"
    end

    @testset "templates" begin
        t = [TemplateStep("make_solution",["stsalt","stbuffer"],"Stir until clear.",Dict{String,Any}()),
             TemplateStep("autoclave",String[],missing,Dict{String,Any}("temperature" => "121 °C","pressure" => "1.1 atm","time" => "20 minute"))]
        r = RecipeEntry("rp_media",missing,saline.ingredients,saline.final_volume,t)
        p = recipe_protocol(r,250u"mL")
        @test types(p) == ["manual_mark","make_solution","autoclave"]
        @test p.steps[1].params["text"] == "Stir until clear."
        @test p.steps[2].params["solutes"][1] == Dict{String,Any}("source" => "stsalt","mass" => "22.5 g")
        @test p.steps[3].params["vessel"] == "vessel" && p.steps[3].params["autoclave"] == "autoclave"
        @test "autoclave" in [x.name for x in p.roles] && isempty(validate_protocol(p).items)

        steps = [TemplateStep("weigh_in",["stsalt"],missing,Dict{String,Any}()),TemplateStep("transfer",String[],missing,Dict{String,Any}()),
                 TemplateStep("weigh_in",["stbuffer"],missing,Dict{String,Any}()),TemplateStep("bring_to_volume",String[],missing,Dict{String,Any}())]
        @test types(recipe_protocol(RecipeEntry("rp_steps",missing,saline.ingredients,saline.final_volume,steps),1)) ==
              ["weigh_in","weigh_in","bring_to_volume"]
    end

    @testset "rejected recipes" begin
        bad = RecipeEntry("rp_bad",missing,saline.ingredients,saline.final_volume,
                          [TemplateStep("weigh_in",["stsalt","nope"],missing,Dict{String,Any}())])
        @test length(recipe_problems(bad)) == 2
        err = try recipe_protocol(bad) catch e e end
        @test err isa ArgumentError && occursin("nope",err.msg) && occursin("stbuffer",err.msg)
        unknown = RecipeEntry("rp_unknown",missing,saline.ingredients,saline.final_volume,
                              [TemplateStep("mix_gently",["stsalt","stbuffer"],missing,Dict{String,Any}())])
        @test_throws ArgumentError recipe_protocol(unknown)
        adds = RecipeEntry("rp_adds",missing,saline.ingredients,saline.final_volume,
                           [TemplateStep("weigh_in",["stsalt","stbuffer"],missing,Dict{String,Any}()),
                            TemplateStep("autoclave",["stsalt"],missing,Dict{String,Any}())])
        @test_throws ArgumentError recipe_protocol(adds)
        @test_throws ArgumentError recipe_protocol(saline,0)
    end

    @testset "compiles against roles" begin
        r = step_roles()
        roles = Dict{String,Location}("vessel" => r["a"][1,1],"stsalt" => r["salt"][1,1],"stbuffer" => r["buffer"][1,1],"stwater" => r["water"][1,1])
        t = MemoryTarget(roles)
        c = compile(recipe_protocol(saline,50u"mL"),t)
        @test succeeded(c)
        @test [i.kind for i in instructions(t)] == [:transfer,:transfer,:transfer]
        @test concentration(stock(r["a"][1,1]),rgt"stsalt") > 0u"g/mL"
    end
end
