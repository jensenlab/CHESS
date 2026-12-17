include(joinpath(@__DIR__, "shared.jl"))

using DocumenterMermaid
using CHESS

build_site("CHESS";
    pages=[
        "Home" => "index.md",
        "Quick Start" => "quickstart.md",
        "Tutorial" => "tutorial.md",
        "Troubleshooting" => "manual/troubleshooting.md",
    ])
