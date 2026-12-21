include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using CHESSAuthoring

build_site("CHESSAuthoring";
    modules=[CHESSAuthoring],
    pages=[
        "Home" => "index.md",
        "Manual" => "manual.md",
        "API Reference" => "api-reference.md",
    ])
