include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using PlateMaps

build_site("PlateMaps";
    pages=[
        "Home" => "index.md",
        "Quick Start" => "quickstart.md",
        "API Reference" => "api-reference.md",
    ])
