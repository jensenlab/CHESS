include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using CHESSParsers

# The jldoctest of register_format! uses CHESSParsers names without loading the package.
Documenter.DocMeta.setdocmeta!(CHESSParsers, :DocTestSetup, :(using CHESSParsers); recursive=true)

build_site("CHESSParsers";
    modules=[CHESSParsers],
    checkdocs=:exports, # every exported name must have a docstring on some page
    pages=[
        "Home" => "index.md",
        "Parsing Instrument Files" => "manual/parsing-instrument-files.md",
        "API Reference" => "api/parsers.md",
    ])
