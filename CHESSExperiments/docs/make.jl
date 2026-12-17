include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

# PlateMaps and RunMaps load the scheduling extension, which the API page documents.
using CHESSExperiments, PlateMaps, RunMaps
using CHESSCore # doctest output prints CHESSCore types unqualified only when Main can see them

build_site("CHESSExperiments";
    modules=[CHESSExperiments],
    checkdocs=:exports, # every exported name must have a docstring on some page
    pages=[
        "Home" => "index.md",
        "Experimental Designs" => "manual/experiments.md",
        "API Reference" => "api/experiments.md",
    ])
