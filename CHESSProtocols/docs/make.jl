include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using CHESSProtocols
using CHESSCore # doctest output prints CHESSCore types unqualified only when Main can see them

build_site("CHESSProtocols";
    modules=[CHESSProtocols],
    checkdocs=:exports, # every exported name must have a docstring on some page
    pages=[
        "Home" => "index.md",
        "Overview" => "manual/protocols.md",
        "Step Types" => "manual/step-types.md",
        "API Reference" => "api/protocols.md",
    ])
