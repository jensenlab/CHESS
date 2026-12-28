using Test, PlateMaps, RunMaps, DataFrames, JSON, Random, CHESSRendering, HiGHS
import RunMaps
import CHESSCore

import PlateMaps: letter_code, wellnames, TYPEKEY,
    lower_bitmatrix, raise_bitmatrix, lower_occupant, raise_occupant, raise_platemap, raise_platemaps

set_optimizer!(HiGHS.Optimizer) # no Gurobi license needed

@testset "PlateMap construction" begin
    wells = trues(2,2)
    occupant = Matrix{Union{Missing,Int}}(missing,2,2)
    @test PlateMap(wells,occupant) isa PlateMap{Int}
    @test PlateMap{Int}(wells) == PlateMap(wells,occupant)

    valid = reshape(Union{Missing,Int}[1,2,3,4],2,2)
    @test PlateMap(wells,valid) isa PlateMap{Int}

    w2 = falses(2,2); w2[1,1]=true
    occ_off = reshape(Union{Missing,Int}[1,missing,missing,missing],2,2)
    occ_off[1,1]=missing; occ_off[2,1]=1 # node at an inactive well
    @test_throws PlateMapError PlateMap(w2,occ_off)

    dup = reshape(Union{Missing,Int}[1,1,missing,missing],2,2)
    @test_throws PlateMapError PlateMap(wells,dup)

    @test_throws DimensionMismatch PlateMap(trues(2,2),Matrix{Union{Missing,Int}}(missing,3,3))

    @test size(PlateMap{Int}(wells)) == (2,2)
end

@testset "interface ergonomics" begin
    wells = trues(2,3)
    occ = reshape(Union{Missing,Symbol}[:a,:b,missing,:c,missing,missing],2,3)
    pm = PlateMap(wells,occ)

    @test pm[1,1] == :a
    @test pm[2,1] == :b
    @test ismissing(pm[1,2])
    @test pm[CartesianIndex(2,2)] == :c

    @test Set(nodes(pm)) == Set([:a,:b,:c])
    @test well_position(pm,:a) == CartesianIndex(1,1)
    @test well_position(pm,:c) == CartesianIndex(2,2)
    @test well_position(pm,:nonexistent) === nothing

    pairs = collect(pm)
    @test length(pairs) == 3
    @test Set(pairs) == Set([:a=>CartesianIndex(1,1),:b=>CartesianIndex(2,1),:c=>CartesianIndex(2,2)])
    @test length(pm) == 3
end


# Samples 1:n of one group, each linked to `np` positive and `nn` negative controls.
function needs_for(n, np = 1, nn = 1; tag = "", into = RunMaps.RunMap())
    for i in 1:n
        s = Symbol("s", tag, i)
        RunMaps.add_run!(into, s)
        for k in 1:np
            RunMaps.link!(into, s, Symbol("p", tag, k), :positive)
        end
        for k in 1:nn
            RunMaps.link!(into, s, Symbol("n", tag, k), :negative)
        end
    end
    return into
end
strategy(; kwargs...) = controls_then_random([:positive, :negative]; kwargs...)
perimeter(cells) = 4 * length(cells) - count(abs(a[1] - b[1]) + abs(a[2] - b[2]) == 1 for a in cells, b in cells)
function contiguous(cells)
    left = Set(cells)
    stack = [pop!(left)]
    while !isempty(stack)
        I = pop!(stack)
        for J in filter(J -> sum(abs, Tuple(J - I)) == 1, collect(left))
            delete!(left, J)
            push!(stack, J)
        end
    end
    return isempty(left)
end
blockcells(plan, p, b) = findall(==(b), plan.blocks[p])
# Every sample links to all copies of its controls, on its own plate only.
function links_stay_on_plate(plan)
    at = Dict(n => p for (p, pm) in enumerate(plan.plates) for n in nodes(pm))
    all(at[e.run] == at[e.linked_run] for e in RunMaps.edges(plan.planned) if e.relation_type != :duplicate)
end

@testset "compact centered blocks" begin
    for n in (1, 7, 24, 50, 60, 81, 96)
        cells = only(PlateMaps.block_wells([n], trues(8, 12)))
        @test length(unique(cells)) == n
        @test contiguous(cells)
        @test perimeter(cells) == minimum(2 * (h + cld(n, h)) for h in 1:min(8, n) if cld(n, h) <= 12)
    end
    cells = only(PlateMaps.block_wells([24], trues(8, 12)))
    @test extrema(I -> I[1], cells) == (3, 6)
    @test extrema(I -> I[2], cells) == (4, 9)

    a, b = PlateMaps.block_wells([24, 24], trues(8, 12))
    @test isempty(intersect(a, b))
    @test all(sum(abs, Tuple(x - y)) > 1 for x in a, y in b) # apart when there is room

    for sizes in ([28, 28], [45, 51], [13, 20, 31]), allowed in (trues(8, 12), inner_wells(8, 12))
        sum(sizes) <= count(allowed) || continue
        blocks = PlateMaps.block_wells(sizes, allowed)
        @test length.(blocks) == sizes
        @test all(contiguous, blocks)
        @test allunique(reduce(vcat, blocks))
        @test all(I -> allowed[I], reduce(vcat, blocks))
    end
    @test_throws PlateMapError PlateMaps.block_wells([97], trues(8, 12))
end

@testset "planning one plate" begin
    needs = needs_for(72)
    plan = plan_plates(needs, strategy(); control_copies = 12)
    @test length(plan.plates) == 1
    @test length(only(plan.plates)) == 96
    df = DataFrame(plan)
    @test count(==(:positive), df.role) == 12
    @test count(==(:sample), df.role) == 72
    @test links_stay_on_plate(plan)
    @test length(RunMaps.linked_runs(plan.planned, :s1; type = :positive)) == 12

    # coverage: every well is near a control of each type
    pm = only(plan.plates)
    for role in (:positive, :negative)
        at = [CartesianIndex(r.row, r.col) for r in eachrow(df) if r.role == role]
        @test maximum(minimum(hypot(Tuple(I - p)...) for p in at) for I in CartesianIndices(pm.wells)) < 3
    end

    @test plan_plates(needs, strategy(); control_copies = 12).plates == plan.plates
    @test plan_plates(needs, strategy(); control_copies = 12, seed = 2).plates != plan.plates
    @test_throws ArgumentError plan_plates(needs, PlacementStrategy(allowed = trues(8, 12), copied = [:positive, :negative],
        steps = [randomly(:sample)]))
end

@testset "partitioning" begin
    # three blocks of 50 samples and 8 control wells fit two plates only if one is split
    needs = needs_for(50; tag = "a")
    needs_for(50; tag = "b", into = needs)
    needs_for(50; tag = "c", into = needs)
    plan = plan_plates(needs, strategy(); control_copies = 4)
    @test length(plan.plates) == 2
    @test sort(length.(plan.plates)) == [91, 91]
    @test links_stay_on_plate(plan)
    @test count(==(:sample), DataFrame(plan).role) == 150

    # no split when it would not save a plate
    two = needs_for(50; tag = "b", into = needs_for(50; tag = "a"))
    plan = plan_plates(two, strategy(); control_copies = 4)
    @test length(plan.plates) == 2
    @test all(p -> maximum(plan.blocks[p]) == 1, 1:2)

    # a block larger than a plate is split evenly
    plan = plan_plates(needs_for(150), strategy(); control_copies = 3)
    @test length.(plan.plates) == [81, 81]

    # a shared control makes one block
    shared = needs_for(10; tag = "b", into = needs_for(10; tag = "a"))
    for i in 1:10, tag in ("a", "b")
        RunMaps.link!(shared, Symbol("s", tag, i), :media, :blank)
    end
    plan = plan_plates(shared, controls_then_random([:positive, :negative, :blank]))
    @test maximum(plan.blocks[1]) == 1

    @test_throws PlateMapError plan_plates(needs_for(1), strategy(allowed = trues(1, 2)))
end

@testset "groups, replicates and surrounding wells" begin
    needs = needs_for(12)
    plan = plan_plates(needs, strategy(); groups = Dict(Symbol("s", i) => (i <= 6 ? "aerobic" : "anaerobic") for i in 1:12))
    @test plan.groups == ["aerobic", "anaerobic"]
    @test length.(plan.plates) == [8, 8]

    RunMaps.link!(needs, :s1, :s1b, :duplicate)
    RunMaps.link!(needs, :s2, :s2b, :duplicate)
    plan = plan_plates(needs, strategy())
    @test length(plan.plates) == 1
    @test RunMaps.linked_runs(plan.planned, :s1b; type = :positive) == [(:p1, 1, 1)]

    plan = plan_plates(needs, strategy(replicates = ReplicatePlates()))
    @test plan.labels == ["p1_r1", "p1_r2"]
    @test length.(plan.plates) == [14, 4]
    @test well_position(plan.plates[1], :s1) == well_position(plan.plates[2], :s1b)
    @test RunMaps.linked_runs(plan.planned, :s1b; type = :positive) == [(:p1, 2, 1)]
    @test links_stay_on_plate(plan)

    separate = plan_plates(needs, strategy(replicates = ReplicatePlates(same_layout = false)))
    @test length.(separate.plates) == [14, 4]
    @test links_stay_on_plate(separate)

    water = RunMaps.RunMap()
    needs_for(20; into = water)
    RunMaps.add_run!(water, :water)
    plan = plan_plates(water, strategy(allowed = inner_wells(8, 12)); surrounding = [:water => :unused])
    @test length(plan.plates) == 1
    @test length(only(plan.plates)) == 96
    df = DataFrame(plan)
    @test count(==(:surrounding), df.role) == 96 - 22
    @test all(==(:water), df.source[df.role.==:surrounding])
end

@testset "moved_score matches role_score" begin
    block = PlateMaps.BlockGeometry([I for I in CartesianIndices((5, 7))][1:31])
    rng = PlateMaps.MersenneTwister(1)
    for method in (Coverage(), MeanDistance(), Maximin(), LatinHypercube(), Hybrid(0.3)), k in (1, 2, 5, 9)
        positions = PlateMaps.shuffle(rng, 1:31)[1:k]
        cache = PlateMaps.prepare(method, block, positions)
        for i in 1:k, q in setdiff(1:31, positions)
            moved = copy(positions)
            moved[i] = q
            @test collect(PlateMaps.moved_score(method, block, positions, cache, i, q)) ≈
                  collect(PlateMaps.role_score(method, block, moved))
        end
    end
end

@testset "methods and solvers" begin
    needs = needs_for(14)
    for method in (RandomFill(), Coverage(), MeanDistance(), Maximin(), LatinHypercube(), Hybrid())
        plan = plan_plates(needs, controls_then_random([:positive, :negative]; method); control_copies = 3)
        @test length(only(plan.plates)) == 20
    end
    block = BlockGeometry(vec(collect(CartesianIndices((4, 5)))))
    worst(method, solver) = begin
        step = spread(:positive, method; solver)
        roles = PlateMaps._place_roles(block.cells, Dict(:positive => 3, :sample => 17),
            [step, randomly(:sample)], Xoshiro(1))
        PlateMaps.role_score(Coverage(), block, findall(==(:positive), roles))
    end
    exact = worst(Coverage(), IntegerProgram())
    @test worst(Coverage(), ExchangeSearch())[1] ≈ exact[1]
    mean_exact = worst(MeanDistance(), IntegerProgram())
    @test worst(MeanDistance(), ExchangeSearch())[2] ≈ mean_exact[2]
    @test mean_exact[2] <= exact[2] + 1e-9
    @test_throws ArgumentError worst(Maximin(), IntegerProgram())
end

@testset "saving and reading a plan" begin
    needs = needs_for(6)
    RunMaps.link!(needs, :s1, (row = 1, copy = 2), :duplicate)
    plan = plan_plates(needs, strategy(method = Hybrid(0.25)); seed = 3, groups = Dict(Symbol("s", i) => ("a", 1) for i in 1:6))
    back = json_to_plan(plan_to_json(plan))
    @test back.plates == plan.plates
    @test back.blocks == plan.blocks
    @test back.groups == plan.groups
    @test back.labels == plan.labels
    @test back.origin == plan.origin
    @test Set(RunMaps.edges(back.planned)) == Set(RunMaps.edges(plan.planned))
    @test RunMaps.runs(back.needs) |> Set == Set(RunMaps.runs(needs))
    @test back.strategy.steps[1].method == Hybrid(0.25)
    @test back.seed == 3
    @test_throws ArgumentError plan_plates(needs_for(1), strategy(); groups = Dict(:s1 => 1.5im))
    @test plate_scene(plan, 1) isa CHESSRendering.Scene
    @test PlateMaps.describe_node(plan.plates[1], plan.planned, :s1).registered
end

# A labware product with a fused `rows` x `cols` well grid, or no wells (`rows == 0`).
function test_plate_product(name,rows,cols)
    estimate = "kind = \"estimate\"\norigin = \"PlateMaps test fixture\"\n"
    slots = rows == 0 ? "" : """
[[layout.slots]]
builder = "grid"
origin_x = "10 mm"
origin_y = "10 mm"
pitch_x = "9 mm"
pitch_y = "9 mm"
rows = $rows
cols = $cols
fused = true
"""
    layout = rows == 0 ? "" : "[layout]\n$slots\n[layout.source]\n$estimate"
    well = rows == 0 ? "" : "[well]\ncapacity = \"200 µL\"\n[well.source]\n$estimate"
    mktempdir() do dir
        file = joinpath(dir,name*".toml")
        write(file,"""
vendor = "Test"
catalog_number = "$name"
product_name = "$name"
[body]
[body.shape]
kind = "box"
length = "127 mm"
width = "85 mm"
height = "14 mm"
[body.source]
$estimate
$layout
$well
""")
        return CHESSCore.register!(CHESSCore.load_entry(CHESSCore.LabwareProduct,file))
    end
end

@testset "CHESSCore extension" begin
    product = test_plate_product("PMTestPlate",4,6)
    @test wells_from_product(product) == trues(4,6)
    shapeless = test_plate_product("PMNotLabware",0,0)
    @test_throws ArgumentError wells_from_product(shapeless)
end

@testset "visualization" begin
    wells = trues(2,2)
    occ = reshape(Union{Missing,Int}[1,2,missing,missing],2,2)
    pm = PlateMap(wells,occ)
    sc = plate_scene(pm)
    @test sc isa CHESSRendering.Scene
    fills = Dict(p.ref=>p.fill for p in sc.prims if p.role===:well)
    @test fills["A1"] == fills["B1"] == "steelblue"             # occupied wells
    @test fills["A2"] == fills["B2"] == CHESSRendering.LIGHT.slot  # empty wells are plain
end

@testset "DataFrame interface" begin
    wells = trues(2,2)
    occ = reshape(Union{Missing,Int}[1,2,missing,missing],2,2)
    pm = PlateMap(wells,occ)
    df = DataFrame(pm)
    @test names(df) == ["well","row","col","active","occupant"]
    @test df.well[1] == "A1"
    @test pm == PlateMap(df)

    df.extra .= "example"
    @test pm == PlateMap(df)

    @test_throws ErrorException PlateMap(DataFrame(a=[1,2],b=[3,4]))

    # a well goes where its row and column say, whatever the order of the table
    occ_big = Matrix{Union{Missing,Int}}(missing,8,12)
    occ_big[2,12] = 1; occ_big[1,1] = 2; occ_big[8,5] = 3
    big = PlateMap(trues(8,12),occ_big)
    big_df = DataFrame(big)
    @test PlateMap(sort(big_df,[:row,:col])) == big
    @test PlateMap(big_df[end:-1:1,:]) == big
    inactive = trues(8,12); inactive[3,3] = false
    @test PlateMap(DataFrame(PlateMap(inactive,occ_big))[end:-1:1,:]) == PlateMap(inactive,occ_big)
    @test_throws ErrorException PlateMap(big_df[1:end-1,:])
    @test_throws ErrorException PlateMap(vcat(big_df[1:end-1,:],big_df[1:1,:]))

    # multi-plate compile-to-one-file round trip
    occ2 = reshape(Union{Missing,Int}[3,4,missing,missing],2,2)
    pm2 = PlateMap(wells,occ2)
    pms = PlateMap[pm,pm2]
    df_multi = DataFrame(pms)
    @test "plate" in names(df_multi)
    @test sort(unique(df_multi.plate)) == [1,2]
    @test platemaps_from_dataframe(df_multi) == pms

    @test_throws ErrorException platemaps_from_dataframe(DataFrame(pm))
end

@testset "batch and JSON interfaces on plates with mixed run names" begin
    occupant = Matrix{Union{Missing,Any}}(missing,2,3)
    occupant[1,1] = :s1
    occupant[2,1] = (:pos,1,3)
    occupant[1,2] = "s2"
    occupant[2,2] = 7
    occupant[1,3] = (strain = :a, copy = 1)
    pm = PlateMap{Any}(trues(2,3),occupant)
    back = json_to_platemap(platemap_to_json(pm))
    @test back isa PlateMap{Any}
    @test back == pm
    @test typeof.(skipmissing(back.occupant)) == typeof.(skipmissing(pm.occupant))

    plates = PlateMap{Any}[pm,pm] # the element type of `plan.plates`
    @test json_to_platemaps(platemaps_to_json(plates)) == plates
    @test platemaps_from_dataframe(DataFrame(plates)) == plates
    @test nrow(DataFrame(plates, RunMap())) == 12

    tuples = Matrix{Union{Missing,Tuple{Symbol,Int}}}(missing,2,2)
    tuples[1,1] = (:pos,1)
    pt = PlateMap(trues(2,2),tuples)
    @test json_to_platemap(platemap_to_json(pt)) == pt
end

@testset "JSON interface" begin
    # run names of the plain number types come back as the types they were saved with
    for (T,a,b) in ((Float64,1.5,2.5),(Bool,true,false),(UInt8,UInt8(2),UInt8(3)),(Int8,Int8(1),Int8(2)))
        occ_t = Matrix{Union{Missing,T}}(missing,2,2); occ_t[1,1] = a; occ_t[2,2] = b
        pm_t = PlateMap(trues(2,2),occ_t)
        @test json_to_platemap(platemap_to_json(pm_t)) == pm_t
        @test json_to_platemap(platemap_to_json(pm_t)) isa PlateMap{T}
    end
    wells = trues(2,2)
    occ = reshape(Union{Missing,Int}[1,2,missing,missing],2,2)
    pm = PlateMap(wells,occ)
    @test json_to_platemap(platemap_to_json(pm)) == pm

    occ_sym = reshape(Union{Missing,Symbol}[:a,:b,missing,missing],2,2)
    pm_sym = PlateMap(wells,occ_sym)
    @test json_to_platemap(platemap_to_json(pm_sym)) == pm_sym

    m = trues(2,2)
    @test raise_bitmatrix(JSON.parse(JSON.json(lower_bitmatrix(m)))) == m

    bad = JSON.parse(JSON.json(Dict(TYPEKEY=>"NotABitMatrix")))
    @test_throws ErrorException raise_bitmatrix(bad)

    bad_pm = JSON.parse(JSON.json(Dict(TYPEKEY=>"NotAPlateMap")))
    @test_throws ErrorException raise_platemap(bad_pm)

    unknown_type = JSON.parse(JSON.json(Dict(TYPEKEY=>"Occupant","size"=>[2,2],"node_type"=>"MadeUpType","data"=>[nothing,nothing,nothing,nothing])))
    @test_throws ErrorException raise_occupant(unknown_type)

    # multi-plate compile-to-one-file round trip
    occ2 = reshape(Union{Missing,Int}[3,4,missing,missing],2,2)
    pm2 = PlateMap(wells,occ2)
    pms = PlateMap[pm,pm2]
    @test json_to_platemaps(platemaps_to_json(pms)) == pms

    bad_batch = JSON.parse(JSON.json(Dict(TYPEKEY=>"NotABatch")))
    @test_throws ErrorException raise_platemaps(bad_batch)
end
