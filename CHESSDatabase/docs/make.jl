include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using CHESS
using CHESS.CHESSDatabase

build_site("CHESSDatabase";
    modules=[CHESSDatabase],
    checkdocs=:exports, # every exported name must have a docstring on some page
    # The API page holds every CHESSDatabase docstring.
    html=(; size_threshold_warn=150_000, size_threshold=400_000),
    pages=[
        "Home" => "index.md",
        "Manual" => [
            "Database Architecture" => "manual/db-architecture.md",
            "The Ledger" => "manual/ledger.md",
            "Committing & Uploading" => "manual/committing-uploading.md",
            "Observations" => "manual/observations.md",
            "Sterility" => "manual/sterility.md",
            "Reconstruction" => "manual/reconstruction.md",
            "Caching & Repair" => "manual/caching-repair.md",
            "Encumbrances" => "manual/encumbrances.md",
            "Instrument Interfaces" => "manual/instrument-interfaces.md",
        ],
        "API Reference" => "api/database.md",
    ])
