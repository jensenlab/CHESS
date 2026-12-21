include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using CHESSRendering

build_site("CHESSRendering";
    pages=[
        "Home" => "index.md",
        "Quick Start" => "quickstart.md",
        "Gallery" => "gallery.md",
        "API Reference" => "api-reference.md",
    ])
