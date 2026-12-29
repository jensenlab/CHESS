include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using CHESSProcessing

build_site("CHESSProcessing";
    modules=[CHESSProcessing],
    checkdocs=:exports, # every exported name must have a docstring on some page
    pages=[
        "Home" => "index.md",
        "Processing Experiment Data" => "manual/processing.md",
        "API Reference" => "api/processing.md",
    ])
