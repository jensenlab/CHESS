include(joinpath(@__DIR__, "..", "..", "docs", "shared.jl"))

using Literate, CHESSCore, CHESSLibrary, PourfectoLibrary, PourfectoCore, Pourfecto

const EXAMPLES_DIR = joinpath(@__DIR__, "..", "examples")
const GENERATED_DIR = joinpath(@__DIR__, "src", "examples")

# Rendered as plain, non-executed code blocks (not `@example`) -- these examples build large
# combinatorial optimization models that require a real solver (Gurobi by default) to actually
# run, which the docs build environment shouldn't depend on.
for name in ("checkerboard", "combinatorial_media", "priority", "in_place", "tempest_scaling")
    Literate.markdown(
        joinpath(EXAMPLES_DIR, name, "$name.jl"),
        GENERATED_DIR;
        documenter=true,
        codefence = "```julia" => "```",
    )
end

# A name listed in a `@docs` block of a manual page is left out of the `@autodocs` of the API page. Documenter
# expands the pages in an order that depends on the file paths, and an object that the API page documented first
# makes the `@docs` block that lists it fail with "duplicate docs".
const MANUAL_DOCS = Set{String}()
for file in readdir(joinpath(@__DIR__, "src", "manual"); join=true)
    endswith(file, ".md") || continue
    for block in eachmatch(r"^```@docs\n(.*?)^```"ms, read(file, String))
        for line in split(block.captures[1], '\n')
            name = strip(line)
            isempty(name) || push!(MANUAL_DOCS, String(last(split(first(split(name, '(')), '.'))))
        end
    end
end

# The jldoctest blocks of the PourfectoCore docstrings use the names and units unqualified, as in a user session.
DocMeta.setdocmeta!(PourfectoCore, :DocTestSetup, :(using PourfectoCore, Unitful; import PourfectoCore: InstrumentModel, SingleChannel, Configuration, Head, Piston, PipetteChannel, ContinuousActuator, SingleRepeater, UnconstrainedPosition, piston_dimension, pistons); recursive=true)

build_site("Pourfecto";
modules=[PourfectoCore, PourfectoLibrary, CHESSCore],
# CHESSCore is listed so that the manual can show the stock and labware table conversions that Pourfecto re-exports;
# the rest of CHESSCore is documented on the CHESSCore site.
checkdocs_ignored_modules=[CHESSCore],
# The single API page lists every documented name, with a source link on each.
html=(; size_threshold=300_000, size_threshold_warn=250_000),
pages = [
    "Home" => "index.md",
    "Quick Start" => "quickstart.md",
    "Manual" => [
        "manual/reagents.md",
        "manual/stocks.md",
        "manual/labware.md",
        "manual/configurations.md",
        "manual/pourfecto_method.md",
        "manual/pourcasts.md",
        "manual/compiling.md",
        "manual/instruments.md",
        "manual/human.md",
        "manual/complexity.md",
        "manual/troubleshooting.md",
    ],
    "Examples" => [
        "examples/checkerboard.md",
        "examples/combinatorial_media.md",
        "examples/priority.md",
        "examples/in_place.md",
        "examples/tempest_scaling.md",
    ],
    "API Reference" => "api_reference.md",
    "Citing Pourfecto" => "citation.md" ,
]

)
