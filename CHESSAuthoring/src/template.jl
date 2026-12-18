# A new library package, ready to hold entries.

const library_directories = ("species", "reagents", "reagent_products", "taxa", "constructs", "strains")

"""
    create_library(directory, name; depends=["CHESSLibrary"])

Write a new library package called `name` (a Julia module name such as `MyLabLibrary`) into the empty or missing
`directory`: its `Project.toml`, module, the directories of the library, a test that loads it and runs
`check_library`, a README and a workflow that runs the tests. `depends` lists the libraries of this repository it
builds on. The `[sources]` of its `Project.toml` point to this repository by a relative path, so the two clones
are expected beside each other. Returns `directory`.
"""
function create_library(directory, name; depends=["CHESSLibrary"])
    occursin(r"^[A-Z][A-Za-z0-9]*$", name) ||
        throw(AuthoringError("$name is not a module name: start with a capital letter and use letters and digits"))
    directory = abspath(expanduser(directory))
    isdir(directory) && !isempty(readdir(directory)) && throw(AuthoringError("$directory is not empty"))
    packages = vcat("CHESSCore", String.(depends))
    uuids = Dict(p => TOML.parsefile(joinpath(repository, p, "Project.toml"))["uuid"] for p in packages
                 if isfile(joinpath(repository, p, "Project.toml")))
    missing_packages = setdiff(packages, keys(uuids))
    isempty(missing_packages) || throw(AuthoringError("not libraries of this repository: $(join(missing_packages, ", "))"))
    here = relpath(repository, directory)
    write_file(path, text) = (mkpath(dirname(joinpath(directory, path))); write(joinpath(directory, path), text))

    write_file("Project.toml", """
        name = "$name"
        uuid = "$(Base.UUID(rand(UInt128)))"
        version = "0.1.0"
        library_schema = 1

        [deps]
        $(join(("$p = \"$(uuids[p])\"" for p in sort(packages)), "\n"))

        [compat]
        julia = "1.12"

        [sources]
        $(join(("$p = {path = \"$(joinpath(here, p))\"}" for p in sort(packages)), "\n"))

        [extras]
        Test = "8dfed614-e22c-5e08-85e1-65c5234f0b40"

        [targets]
        test = ["Test"]
        """)
    write_file("src/$name.jl", """
        module $name

        using $(join(packages, ", "))

        # The entries of this library are the TOML files in library/, one file per entry.
        CHESSCore.@library_data "../library"
        CHESSCore.@define_chemistry "../library"

        function __init__()
            CHESSCore.register_lab($name)
            CHESSCore.register_acid_base_systems!($name)
        end

        end # module $name
        """)
    for dir in vcat(collect(library_directories), "PourfectoLibrary" in depends ? ["labware_entries"] : String[])
        write_file("library/$dir/.gitkeep", "")
    end
    write_file("test/runtests.jl", """
        using Test, CHESSCore, $name

        @testset "$name" begin
            @test $name in CHESSCore.labmodules
            @test isnothing(CHESSCore.check_library($name; releases = String[]))
        end
        """)
    write_file("README.md", """
        # $name

        A library of CHESS data: one TOML file per entry, in the directories of `library/`. Add entries with the
        `add-reagent` and `add-strain` skills of the CHESS repository, and check the library with
        `chess-author.jl check`.
        """)
    write_file(".gitignore", "Manifest.toml\n")
    write_file(".github/workflows/CI.yml", """
        name: CI

        on:
          pull_request:
          push:
            branches: [main]

        jobs:
          test:
            runs-on: ubuntu-latest
            steps:
              - uses: actions/checkout@v4
                with:
                  fetch-depth: 0
              - uses: actions/checkout@v4
                with:
                  repository: jensenlab/CHESS
                  path: ../CHESS
              - uses: julia-actions/setup-julia@v2
                with:
                  version: "1.12"
              - uses: julia-actions/julia-runtest@v1
        """)
    directory
end
