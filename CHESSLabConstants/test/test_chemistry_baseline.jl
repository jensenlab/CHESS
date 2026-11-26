# The reagent and species data files reproduce the registry that was defined by @species/@reagent source lines:
# `chemistry_baseline.txt` is a dump of that registry (fields, dissolutions, products, acid/base systems and the water
# correction), written by tools/dump_chemistry.jl before the source lines were removed. Species and reagent lines carry
# the hash; it does not depend on the CHESSCore build, so a changed identity shows as a changed line.
include(joinpath(@__DIR__,"..","tools","dump_chemistry.jl"))

@testset "Reagent and species data match the recorded registry" begin
    current = split(sprint(dump_chemistry),'\n';keepempty=false)
    baseline = readlines(joinpath(@__DIR__,"chemistry_baseline.txt"))
    @test length(current) == length(baseline)
    changed = [(b,c) for (b,c) in zip(baseline,current) if b != c]
    @test isempty(changed)
    # name the first differences, not the whole dump
    foreach(((b,c),) -> println("baseline: $b\ncurrent:  $c"),first(changed,5))
end

@testset "Reagent identity is name, type, molar mass and density" begin
    # `hash` of a reagent covers its type name, name, molar mass and density, so a reagent built again from those
    # fields has the same hash (the baseline above holds the hashes themselves)
    reagents = [getfield(CHESSLabConstants,n) for n in names(CHESSLabConstants;all=true) if isdefined(CHESSLabConstants,n) && getfield(CHESSLabConstants,n) isa CHESSCore.Reagent]
    @test length(reagents) == count(startswith("reagent "),readlines(joinpath(@__DIR__,"chemistry_baseline.txt")))
    @test all(r -> typeof(r)(r.name,r.molecular_weight,r.density) == r && hash(typeof(r)(r.name,r.molecular_weight,r.density)) == hash(r),reagents)
end
