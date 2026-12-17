include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using DocumenterMermaid
using CHESS
using CHESS.CHESSCore

build_site("CHESSCore";
    modules=[CHESSCore],
    checkdocs=:exports, # every exported name must have a docstring on some page
    pages=[
        "Home" => "index.md",
        "Manual" => [
            "Locations" => "manual/core-concepts.md",
            "Movement & Occupancy" => "manual/movement.md",
            "Environmental Attributes & Inheritance" => "manual/attributes.md",
            "Reagents & Species" => "manual/reagents-species.md",
            "Stocks" => "manual/stocks.md",
            "Organisms & Cultures" => "manual/organisms-cultures.md",
            "Composition & Solution Chemistry" => "manual/composition.md",
            "Acid/Base Chemistry" => "manual/acid-base.md",
            "Wells: Depositing & Transferring Material" => "manual/wells.md",
            "Reads & Instrument Measurements" => "manual/reads.md",
            "Registering Lab Constants" => "manual/registering-lab-constants.md",
            "Interop" => "manual/interop.md",
        ],
        "API Reference" => [
            "Overview & Errors" => "api/core.md",
            "Locations & Operations" => "api/core-locations.md",
            "Products & Registries" => "api/core-products.md",
            "Stocks" => "api/core-stocks.md",
            "Solution Chemistry" => "api/core-chemistry.md",
            "Attributes & Reads" => "api/core-environment.md",
            "Interop" => "api/core-interop.md",
        ],
    ])
