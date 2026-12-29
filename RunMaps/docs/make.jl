include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using RunMaps

build_site("RunMaps";
    modules=[RunMaps],
    checkdocs=:exports, # every exported name must have a docstring on some page
    pages=[
        "Home" => "index.md",
        "Run Maps" => "manual/runmaps.md",
        "API Reference" => "api/runmaps.md",
    ])
