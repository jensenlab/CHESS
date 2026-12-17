include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using CHESS
using CHESS.CHESSLibrary

build_site("CHESSLibrary";
    modules=[CHESSLibrary],
    checkdocs=:exports, # every exported name must have a docstring on some page
    # The API page lists hundreds of registered reagents and organisms.
    html=(; size_threshold_warn=150_000, size_threshold=400_000),
    pages=[
        "Home" => "index.md",
        "API Reference" => "api/library.md",
    ])
