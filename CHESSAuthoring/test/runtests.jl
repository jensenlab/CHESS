using Test, TOML
using CHESSAuthoring
using CHESSAuthoring: file_changes, token, load_problem

const strain = Dict{String,Any}("kind" => "strain", "added_by" => "A Scientist", "name" => "EAL_01",
    "display_name" => "Examplococcus alpha 01", "taxon" => "Examplococcus_alpha", "creator" => "ABC",
    "source" => "A. Colleague",
    "biosafety_level" => Dict("value" => 1, "source" => Dict("kind" => "estimate", "origin" => "the species")),
    "new_taxon" => Dict("name" => "Examplococcus_alpha", "scientific_name" => "Examplococcus alpha"),
    "aliases" => [Dict("kind" => "XCC", "value" => "XCC \"1\"")])

# A library package of its own with a git remote, as the private library of a lab.
function throwaway_library(root)
    library = joinpath(root, "clone")
    remote = joinpath(root, "remote.git")
    mkpath(joinpath(library, "src")); mkpath(joinpath(library, "library", "taxa"))
    write(joinpath(library, "Project.toml"), """
        name = "ThrowawayLibrary"
        uuid = "5b0a1f7e-2f0e-4a43-9a0c-6a2f0f3c1d11"
        version = "0.1.0"
        library_schema = 1

        [deps]
        CHESSCore = "69a75495-4bbf-4cc1-abd0-11bfacf319d1"
        CHESSLibrary = "51347251-55e0-4e7d-9685-600600911616"
        """)
    write(joinpath(library, "src", "ThrowawayLibrary.jl"), """
        module ThrowawayLibrary
        using CHESSCore, CHESSLibrary
        CHESSCore.@library_data "../library"
        CHESSCore.@define_chemistry "../library"
        function __init__()
            CHESSCore.register_lab(ThrowawayLibrary)
            CHESSCore.register_acid_base_systems!(ThrowawayLibrary)
        end
        end
        """)
    write(joinpath(library, "library", "taxa", "Examplococcus_beta.toml"), "scientific_name = \"Examplococcus beta\"\n")
    git(args...) = run(Cmd(`git -c init.defaultBranch=main $(collect(args))`; dir=library))
    run(`git -c init.defaultBranch=main init --quiet --bare $remote`)
    git("init", "--quiet")
    git("config", "user.name", "Test"); git("config", "user.email", "test@example.invalid")
    git("add", "-A"); git("commit", "--quiet", "-m", "Start")
    git("remote", "add", "origin", remote); git("push", "--quiet", "-u", "origin", "main")
    library
end

@testset "CHESSAuthoring" begin
    @testset "a strain's files" begin
        mktempdir() do library
            changes = file_changes(strain, library)
            @test [c.path for c in changes] == ["library/taxa/Examplococcus_alpha.toml", "library/strains/EAL_01.toml"]
            table = TOML.parse(changes[2].content)
            @test table["alias"][1]["value"] == "XCC \"1\""
            @test table["properties"]["biosafety_level"]["source"]["kind"] == "estimate"
            @test token(changes) == token(file_changes(strain, library))
        end
    end

    @testset "required and unknown fields are all reported" begin
        bad = Dict("kind" => "strain", "added_by" => "A", "name" => "../x", "colour" => "red")
        problems = mktempdir() do library
            try
                file_changes(bad, library); String[]
            catch e
                e.problems
            end
        end
        for field in ("name", "display_name", "taxon", "source", "creator", "biosafety_level", "colour")
            @test any(startswith("$field:"), problems)
        end
    end

    @testset "a reagent's files" begin
        mktempdir() do library
            spec = Dict("kind" => "reagent", "added_by" => "A", "name" => "salt", "display_name" => "Salt",
                "phase" => "solid", "evidence" => ["Vendor sheet."],
                "composition" => Dict("species" => [Dict("name" => "Na⁺", "coefficient" => 1)]),
                "products" => [Dict("supplier" => "S", "catalog_number" => "1")])
            table = TOML.parse(only(file_changes(spec, library)).content)
            @test table["composition"]["species"] == [Dict("name" => "Na⁺", "coefficient" => 1)]
            @test table["product"][1]["catalog_number"] == "1"
        end
    end

    @testset "the reason a library does not load" begin
        @test load_problem("ERROR: LoadError: x\ncaused by: ArgumentError: no taxa entry\nstack") == ["no taxa entry"]
    end

    @testset "preview and publish" begin
        mktempdir() do root
            library = throwaway_library(root)
            shown = preview(library, strain)
            @test !isfile(joinpath(library, "library", "strains", "EAL_01.toml"))
            @test_throws AuthoringError publish(library, strain, "wrong"; via="push")
            publish(library, strain, shown.token; via="push")
            @test isfile(joinpath(library, "library", "strains", "EAL_01.toml"))
            @test isempty(readchomp(Cmd(`git status --porcelain`; dir=library)))
            @test readchomp(Cmd(`git rev-parse HEAD`; dir=library)) == readchomp(Cmd(`git rev-parse origin/main`; dir=library))
            @test isempty(check(library))
            @test collisions(library) isa Vector{String}
            @test any(e -> e["name"] == "EAL_01", search(library, ["XCC"]))
            again = merge(strain, Dict("name" => "EAL_02"))
            delete!(again, "new_taxon")
            delete!(again, "aliases")
            @test_throws AuthoringError preview(library, again) # same display name
            rm(CHESSAuthoring.workspace(library); recursive=true, force=true)
        end
    end
end

@testset "corrections" begin
    using CHESSAuthoring: edit_toml
    text = """
        # Added by A.
        # Vendor sheet.
        display_name = "Salt"
        phase = "solid"

        [composition]
        formula = "NaCl"
        pubchemid = 1
        species = [
          { name = "Na⁺", coefficient = 1 },
          { name = "Cl⁻", coefficient = 1 },
        ]

        [[product]]
        supplier = "S"
        """
    problems = String[]
    new = edit_toml(text, ["composition.pubchemid" => 5234, "density" => "2.16 g/mL"], String[], problems)
    @test isempty(problems)
    table = TOML.parse(new)
    @test table["composition"]["pubchemid"] == 5234 && table["density"] == "2.16 g/mL"
    @test table["composition"]["species"][2]["name"] == "Cl⁻"          # untouched
    @test startswith(new, "# Added by A.\n# Vendor sheet.\ndisplay_name")  # comments kept
    @test occursin("density = \"2.16 g/mL\"\n\n[composition]", new)         # new top-level key stays above the sections
    # a list is replaced whole, a key is removed, a missing section is added
    new = edit_toml(text, ["composition.species" => [Dict("name" => "Na⁺", "coefficient" => 1)], "evidence.note" => "x"],
                    ["composition.formula"], problems)
    table = TOML.parse(new)
    @test length(table["composition"]["species"]) == 1 && !haskey(table["composition"], "formula")
    @test table["evidence"]["note"] == "x" && table["product"][1]["supplier"] == "S"
    @test isempty(problems)
    # a list of tables is left to hand editing
    edit_toml(text, ["product.supplier" => "T"], String[], problems)
    @test any(occursin("list of tables", p) for p in problems)

    mktempdir() do library
        mkpath(joinpath(library, "library", "reagents"))
        write(joinpath(library, "library", "reagents", "salt.toml"), text)
        spec = Dict("kind" => "correction", "added_by" => "A Scientist", "entry" => "reagents", "name" => "salt",
                    "reason" => "PubChem ID was wrong", "set" => Dict("composition.pubchemid" => 5234))
        change = only(file_changes(spec, library))
        @test !change.new && change.path == "library/reagents/salt.toml"
        @test TOML.parse(change.content)["composition"]["pubchemid"] == 5234
        @test occursin("# Corrected by A Scientist: PubChem ID was wrong", change.content)
        shown = CHESSAuthoring.summary_text([change])
        @test occursin("  - pubchemid = 1", shown) && occursin("  + pubchemid = 5234", shown)
        @test occursin("  + # Corrected by A Scientist", shown) && !occursin("display_name", shown)
        @test_throws AuthoringError file_changes(merge(spec, Dict("name" => "missing")), library)
        @test_throws AuthoringError file_changes(merge(spec, Dict("set" => Dict("display_name" => "x"), "entry" => "strains")), library)
        @test_throws AuthoringError file_changes(merge(spec, Dict("set" => Dict("name" => "x"))), library)
        @test_throws AuthoringError file_changes(merge(spec, Dict("set" => Dict("composition.pubchemid" => 1))), library) # no change
    end
end

@testset "build_catalog" begin
    mktempdir() do library
        mkpath(joinpath(library, "library"))
        write(joinpath(library, "Project.toml"), "name = \"CatalogTestLibrary\"\n")
        # a page with a library from outside the repository is not written inside a git working tree
        err = try build_catalog(joinpath(CHESSAuthoring.repository, "catalog_test.html"), library); nothing catch e e end
        @test err isa AuthoringError
        @test any(occursin("git working tree", p) for p in err.problems)
        @test !isfile(joinpath(CHESSAuthoring.repository, "catalog_test.html"))
    end
end

@testset "a new library" begin
    mktempdir() do root
        library = joinpath(root, "NewLabLibrary")
        @test create_library(library, "NewLabLibrary") == library
        project = TOML.parsefile(joinpath(library, "Project.toml"))
        @test project["name"] == "NewLabLibrary" && project["library_schema"] == 1
        @test haskey(project["deps"], "CHESSCore") && haskey(project["deps"], "CHESSLibrary")
        @test isdir(joinpath(library, "library", "strains")) && isfile(joinpath(library, "test", "runtests.jl"))
        @test_throws AuthoringError create_library(library, "NewLabLibrary") # not empty
        @test_throws AuthoringError create_library(joinpath(root, "other"), "not a name")
        @test_throws AuthoringError create_library(joinpath(root, "other"), "OtherLibrary"; depends=["NoSuchLibrary"])
        # the new library loads, is checked and takes an addition
        @test isempty(check(library))
        spec = Dict("kind" => "strain", "added_by" => "A", "name" => "NEW_01", "display_name" => "New strain",
            "taxon" => "Examplococcus_alpha", "creator" => "ABC", "source" => "A. Colleague",
            "biosafety_level" => Dict("value" => 1, "source" => Dict("kind" => "estimate", "origin" => "the species")),
            "new_taxon" => Dict("name" => "Examplococcus_alpha", "scientific_name" => "Examplococcus alpha"))
        @test occursin("NEW_01", preview(library, spec).summary)
        rm(CHESSAuthoring.workspace(library); recursive=true, force=true)
    end
end

@testset "labware entries" begin
    entry = Dict{String,Any}("kind" => "labware_entry", "added_by" => "A Scientist", "model" => "Cobra",
        "labware" => "AltemisBox", "description" => "Tested with the Cobra on 2026-12-01: all eight channels reach the wells.",
        "aspirate" => Dict("archetype" => "sliding_window", "v_spacing" => 1, "h_spacing" => 1),
        "dispense" => Dict("archetype" => "sliding_window", "v_out" => true, "height" => "2 mm"),
        "source" => Dict("kind" => "measured", "by" => "A Scientist", "date" => "2026-12-01"))
    mktempdir() do library
        change = only(file_changes(entry, library))
        @test change.path == "library/labware_entries/Cobra_AltemisBox.toml" && change.new
        table = TOML.parse(change.content)
        @test table["model"] == "Cobra" && table["aspirate"]["h_spacing"] == 1 && table["dispense"]["v_out"] == true
        @test table["source"]["kind"] == "measured" && table["source"]["by"] == "A Scientist"
        # an estimate is not a confirmation
        problems = try file_changes(merge(entry, Dict("source" => Dict("kind" => "estimate", "origin" => "guess"))), library); String[] catch e e.problems end
        @test any(occursin("confirmed on the instrument", p) for p in problems)
        @test_throws AuthoringError file_changes(filter(p -> first(p) ∉ ("aspirate", "dispense"), entry), library)
        @test_throws AuthoringError file_changes(merge(entry, Dict("aspirate" => Dict("archetype" => "fan"))), library)
        @test_throws AuthoringError file_changes(filter(p -> first(p) != "description", entry), library)
    end
    mktempdir() do root
        library = create_library(joinpath(root, "PfLabLibrary"), "PfLabLibrary"; depends=["CHESSLibrary", "PourfectoLibrary"])
        @test isdir(joinpath(library, "library", "labware_entries"))
        shown = preview(library, entry)
        @test occursin("Cobra_AltemisBox", shown.summary)
        # the copy of the library loads with the entry, so a labware that does not exist is refused
        @test_throws AuthoringError preview(library, merge(entry, Dict("labware" => "NoSuchLabware")))
        rm(CHESSAuthoring.workspace(library); recursive=true, force=true)
    end
end

@testset "products, instruments and configurations" begin
    labware = Dict{String,Any}("kind" => "labware", "added_by" => "A Scientist", "name" => "TestTube5",
        "data" => Dict{String,Any}("vendor" => "Example Vendor", "catalog_number" => "TT-5", "product_name" => "5 mL test tube",
            "interfaces" => ["Conical15Bore"],
            "body" => Dict("shape" => Dict("kind" => "cylinder", "diameter" => "12 mm", "height" => "75 mm"),
                           "source" => Dict("kind" => "measured", "by" => "A Scientist", "date" => "2026-12-08")),
            "layout" => Dict("slots" => [Dict("name" => "A1", "x" => "6 mm", "y" => "6 mm", "fused" => true)],
                             "source" => Dict("kind" => "estimate", "origin" => "one well at the axis of the tube")),
            "well" => Dict("capacity" => "5000 µL", "shape" => Dict("kind" => "cylinder", "diameter" => "10 mm", "height" => "64 mm"),
                           "source" => Dict("kind" => "estimate", "origin" => "capacity from the vendor page; inner size estimated"))))
    mktempdir() do library
        change = only(file_changes(labware, library))
        @test change.path == "library/labware/TestTube5.toml" && change.new
        table = TOML.parse(change.content)
        @test table["vendor"] == "Example Vendor" && table["body"]["source"]["date"] isa CHESSAuthoring.Dates.Date
        @test table["layout"]["slots"][1]["name"] == "A1" && table["well"]["shape"]["kind"] == "cylinder"
        @test findfirst("[body]", change.content) < findfirst("[well]", change.content)
        @test_throws AuthoringError file_changes(merge(labware, Dict("data" => Dict("vendor" => "V"))), library)
        @test_throws AuthoringError file_changes(filter(p -> first(p) != "data", labware), library)
        @test_throws AuthoringError file_changes(Dict("kind" => "configuration", "added_by" => "A", "name" => "x_default",
            "data" => Dict("description" => "no instrument")), library)
    end
    mktempdir() do root
        library = create_library(joinpath(root, "ToolsLibrary"), "ToolsLibrary")
        @test occursin("TestTube5", preview(library, labware).summary)
        # the loader refuses a shape that is not one
        bad = deepcopy(labware); bad["data"]["well"]["shape"]["kind"] = "blob"
        @test_throws AuthoringError preview(library, bad)
        # a catalog number already in a library is shown
        same_catalog = deepcopy(labware); same_catalog["name"] = "OtherTube"
        same_catalog["data"]["vendor"] = "Corning"; same_catalog["data"]["catalog_number"] = "430791"
        err = try preview(library, same_catalog); nothing catch e e end
        @test err isa AuthoringError && any(occursin("430791", p) for p in err.problems)
        @test occursin("OtherTube", preview(library, merge(same_catalog, Dict("not_a_duplicate" => "another tube"))).summary)
        rm(CHESSAuthoring.workspace(library); recursive=true, force=true)
    end
end

@testset "removal rule" begin
    git(dir, args...) = run(pipeline(`git -C $dir -c user.name=Test -c user.email=test@example.org $args`; stdout=devnull))
    problems(library) = try check(library); String[] catch e e isa AuthoringError ? e.problems : rethrow() end
    mktempdir() do root
        library = create_library(joinpath(root, "ReleasedLibrary"), "ReleasedLibrary")
        species = joinpath(library, "library", "species")
        write(joinpath(species, "rl_ion.toml"), "display_name = \"Released ion\"\ncharge = 1\nformula = \"Li\"\n")
        # a copy of an entry of CHESSLibrary, which defines the same name
        cp(joinpath(CHESSAuthoring.repository, "CHESSLibrary", "library", "species", "AlanineAnion.toml"), joinpath(species, "AlanineAnion.toml"))
        git(library, "init", "-q", "-b", "main"); git(library, "add", "-A"); git(library, "commit", "-qm", "first release")
        git(library, "tag", "ReleasedLibrary-v0.1.0")
        @test isempty(problems(library))
        # removing an entry of a released version is refused
        git(library, "rm", "-q", "library/species/rl_ion.toml"); git(library, "commit", "-qm", "remove")
        @test any(occursin("species/rl_ion was released in 0.1.0 and has been removed", p) for p in problems(library))
        # an entry that a dependency defines may be removed
        git(library, "rm", "-q", "library/species/AlanineAnion.toml"); git(library, "commit", "-qm", "remove the copy")
        @test !any(occursin("AlanineAnion", p) for p in problems(library))
        # a name removed in an earlier release is not used again; releasing the removal makes it a different problem
        git(library, "tag", "ReleasedLibrary-v0.2.0")
        write(joinpath(species, "rl_ion.toml"), "display_name = \"Released ion\"\ncharge = 1\nformula = \"Li\"\n")
        @test any(occursin("species/rl_ion was removed in an earlier release and its name is used again", p) for p in problems(library))
        # the name a dependency defines may be defined again
        cp(joinpath(CHESSAuthoring.repository, "CHESSLibrary", "library", "species", "AlanineAnion.toml"), joinpath(species, "AlanineAnion.toml"))
        @test !any(occursin("AlanineAnion", p) for p in problems(library))
        rm(CHESSAuthoring.workspace(library); recursive=true, force=true)
    end
end
