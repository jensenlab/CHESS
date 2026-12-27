include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using CHESS
using CHESS.CHESSLibrary

# The data of the Library Catalog page. It is built in a separate Julia process, so that the Pourfecto packages the
# catalog loads stay out of this one.
let tools = joinpath(@__DIR__, "..", "tools"), assets = joinpath(@__DIR__, "src", "assets", "catalog")
    mkpath(assets)
    foreach(f -> cp(joinpath(tools, "catalog", f), joinpath(assets, f); force=true), ["catalog.js", "catalog.css"])
    run(`$(Base.julia_cmd()) --startup-file=no $(joinpath(tools, "build_catalog.jl")) -o $(joinpath(assets, "catalog-data.js"))`)
end

build_site("CHESSLibrary";
    modules=[CHESSLibrary],
    checkdocs=:exports, # every exported name must have a docstring on some page
    # The API page lists hundreds of registered reagents and organisms.
    html=(; size_threshold_warn=150_000, size_threshold=400_000),
    pages=[
        "Home" => "index.md",
        "Library Data Files" => "manual/library-data.md",
        "Library Catalog" => "api/catalog.md",
        "API Reference" => "api/library.md",
    ])
