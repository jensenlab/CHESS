# `pourcast_to_json` followed by `json_to_pourcast` returns the Pourcast it started from.

using JSON
import Dates: Date

# Field-by-field comparison. `==` on a Pourcast, a Configuration or a Labware compares identity or arrays.
same_value(a::Union{Number,AbstractString,Symbol,Nothing,Missing,Type,Function},b) = isequal(a,b)
same_value(a::AbstractDict,b) = b isa AbstractDict && Set(keys(a)) == Set(keys(b)) && all(k->same_value(a[k],b[k]),keys(a))
same_value(a::AbstractSet,b) = a == b
same_value(a::Union{Tuple,AbstractArray},b) = (b isa Tuple || b isa AbstractArray) && size(collect(a)) == size(collect(b)) && all(same_value.(collect(a),collect(b)))
same_value(a::CHESSCore.Stock,b) = typeof(a) == typeof(b) && a == b
same_value(a::CHESSCore.Labware,b::CHESSCore.Labware) = CHESSCore.product(a) === CHESSCore.product(b) && CHESSCore.name(a) == CHESSCore.name(b) &&
    same_value(CHESSCore.stock.(CHESSCore.wells(a)),CHESSCore.stock.(CHESSCore.wells(b)))
same_value(a,b) = nameof(typeof(a)) == nameof(typeof(b)) && all(f->same_value(getfield(a,f),getfield(b,f)),fieldnames(typeof(a)))

function test_roundtrip(pc::Pourcast)
    pc2 = json_to_pourcast(pourcast_to_json(pc))
    for f in fieldnames(Pourcast)
        @testset "$f" begin
            @test same_value(getfield(pc,f),getfield(pc2,f))
        end
    end
    return pc2
end

abstract type ExternalRoundtripInstrument <: InstrumentModel end

@testset "Pourcast round trip" begin
    salt = CHESSLibrary.sodium_chloride
    water = CHESSLibrary.water

    # integer volumes and a unit conversion give Rational amounts
    units = DataFrame(volume=["µL"],water=["percent"],sodium_chloride=["g/L"])
    sources = df_to_labware(DataFrame(labware=["Conical50","Conical50"],name=["saline","water"],well=["A1","A1"],
        volume=[40_000,40_000],water=[100,100],sodium_chloride=[9,0]),units;reagent_context=CHESSLibrary)
    targets = df_to_labware(DataFrame(labware=fill("WP96",3),name=fill("target_plate",3),well=["A1","B1","C1"],
        volume=[200,200,200],water=[100,100,100],sodium_chloride=[9,6,3]),units;reagent_context=CHESSLibrary)
    push!(targets,build_location(lookup_product("WP96"),"spare_plate")) # no filled well

    configs = [configurations[n] for n in ["eight_channel_vertical_default","nimbus_default","tempest_default"]]
    pc = pourfecto(sources,targets,configs;priority=PriorityDict("sodium_chloride"=>1))

    @testset "scheduled, three configurations" begin
        pc2 = test_roundtrip(pc)
        @test PourfectoCore.source_stocks(pc2)[1] == PourfectoCore.source_stocks(pc)[1]
        @test haskey(CHESSCore.liquids(PourfectoCore.source_stocks(pc2)[1]),water)
        mktempdir() do dir
            PourfectoCore.compile(joinpath(dir,"reloaded"),pc2)
            @test isdir(joinpath(dir,"reloaded"))
        end
    end

    @testset "planning only, with a powder source" begin
        planned = PourfectoCore.planner(CHESSCore.Stock[5u"g"*salt,10u"mL"*water],
            CHESSCore.Stock[100u"µL"*(1u"g"*salt+100u"mL"*water)])
        test_roundtrip(planned)
    end

    @testset "unregistered reagents that share a name with a registered one" begin
        own_water = Liquid("water",missing,missing)
        own_solid = Solid("A",missing,missing)
        planned = PourfectoCore.planner(CHESSCore.Stock[5u"g"*own_solid,10u"mL"*own_water],
            CHESSCore.Stock[100u"µL"*(1u"g"*own_solid+100u"mL"*own_water)])
        test_roundtrip(planned)
    end

    @testset "an unregistered reagent keeps its molar mass and density" begin
        own_solid = Solid("unregistered_salt_for_roundtrip",58.44u"g/mol",2.16u"g/mL")
        own_liquid = Liquid("unregistered_liquid_for_roundtrip",missing,0.9u"g/mL")
        planned = PourfectoCore.planner(CHESSCore.Stock[5u"g"*own_solid,10u"mL"*own_liquid],
            CHESSCore.Stock[100u"µL"*(1u"g"*own_solid+100u"mL"*own_liquid)])
        back = json_to_pourcast(pourcast_to_json(planned))
        reagents = Dict(CHESSCore.name(r) => r for r in CHESSCore.all_components(PourfectoCore.source_stocks(back)) if r isa CHESSCore.Reagent)
        @test CHESSCore.molecular_weight(reagents["unregistered_salt_for_roundtrip"]) ≈ 58.44u"g/mol"
        @test CHESSCore.density(reagents["unregistered_salt_for_roundtrip"]) ≈ 2.16u"g/mL"
        @test ismissing(CHESSCore.molecular_weight(reagents["unregistered_liquid_for_roundtrip"]))
        @test CHESSCore.density(reagents["unregistered_liquid_for_roundtrip"]) ≈ 0.9u"g/mL"
        # a file saved before the values were recorded still loads, without them
        d = JSON.parse(pourcast_to_json(planned))
        for r in values(d["reagents"]); delete!(r,"molecular_weight"); delete!(r,"density"); end
        old = json_to_pourcast(JSON.json(d))
        @test any(r -> r isa CHESSCore.Reagent && ismissing(CHESSCore.density(r)),CHESSCore.all_components(PourfectoCore.source_stocks(old)))
    end

    @testset "labware lots and attributes" begin
        lw = PourfectoCore.source_labware(pc)[1]
        lw.lot = CHESSCore.Lot("Acme Supply","C-100","LOT42";quantity=50u"mL",received=Date(2026,10,14))
        CHESSCore.set_attribute!(lw,CHESSCore.attribute_kinds[:Temperature](4u"°C"))
        pc2 = json_to_pourcast(pourcast_to_json(pc))
        back = PourfectoCore.source_labware(pc2)[1]
        @test CHESSCore.lot(back) == CHESSCore.lot(lw)
        @test CHESSCore.lot(back).received == Date(2026,10,14)
        @test CHESSCore.quantity(only(values(CHESSCore.attributes(back)))) ≈ 4u"°C"
        @test isnothing(CHESSCore.lot(PourfectoCore.source_labware(pc2)[2]))
        # a file saved before lots and attributes were recorded still loads
        d = JSON.parse(pourcast_to_json(pc))
        delete!(d,"source_labware_details"); delete!(d,"target_labware_details")
        old = json_to_pourcast(JSON.json(d))
        @test isnothing(CHESSCore.lot(PourfectoCore.source_labware(old)[1]))
    end

    @testset "a file without labware lists and reagent records" begin
        d = JSON.parse(pourcast_to_json(pc))
        foreach(k->delete!(d,k),["source_labware_list","target_labware_list","reagents"])
        old = json_to_pourcast(JSON.json(d))
        @test CHESSCore.name.(PourfectoCore.target_labware(old)) == ["target_plate"]
    end

    @testset "every registered configuration" begin
        for name in sort!(filter(endswith("_default"),collect(keys(configurations))))
            c = configurations[name]
            @testset "$name" begin
                @test same_value(c,PourfectoCore.json_to_config(PourfectoCore.config_to_json(c)))
            end
        end
    end

    @testset "an instrument model defined outside PourfectoCore" begin
        piston = Piston{ContinuousActuator,SingleRepeater}((20u"µL",200u"µL"),(20u"µL",200u"µL"),1)
        h = Head{ExternalRoundtripInstrument}([piston],[PourfectoCore.PipetteChannel(220u"µL")],trues(1,1))
        c = Configuration{ExternalRoundtripInstrument}(h,[UnconstrainedPosition("Deck",true,true,"square")])
        json = PourfectoCore.config_to_json(c)
        @test same_value(c,PourfectoCore.json_to_config(json))
        @test_throws "no instrument model named" PourfectoCore.json_to_config(replace(json,"ExternalRoundtripInstrument"=>"Missing"))
    end

    @testset "display of a Pourcast with configurations" begin
        @test occursin("Pourcast(",repr(pc))
        @test occursin("Pourcast(",repr(MIME("text/plain"),pc;context=:limit=>true))
        # compact: a summary line, not the stocks, labware and model variables
        @test length(repr(pc)) < 300
        @test length(repr(MIME("text/plain"),pc)) < 2000
        @test occursin("configurations",repr(pc))
        @test length(sprint(PourfectoCore.pourcast_details,pc)) > length(repr(pc))
    end
end
