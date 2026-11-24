# Seed a CHESS database with the unit tree in src/locations/lab-structure.md.
#
#   julia --project=<env with CHESSDatabase and CHESSLabConstants> CHESSLabConstants/tools/seed_lab_structure.jl lab.db            # dry run: checks the table
#   julia --project=<env with CHESSDatabase and CHESSLabConstants> CHESSLabConstants/tools/seed_lab_structure.jl lab.db --write    # creates the units
#
# The table has the columns `What it is` (a registered product name, or a plain label such as Room or Shelf for a place with no modeled structure), `What we call it`, `Where it is` (the name of
# the parent unit, empty for the root) and `Notes`. Parents must come before their children. A parent is found by
# its name alone, so the name must be unique among the units that can be a parent.

using CHESSCore

"""
    read_lab_structure(path) -> Vector{NamedTuple}

The rows of the first table in `path` as `(kind, name, parent, notes)`, skipping the header, the separator and
empty rows.
"""
function read_lab_structure(path::AbstractString)
    rows = NamedTuple[]
    seen_header = false
    for line in eachline(path)
        startswith(line, "|") || (seen_header && break; continue)
        cells = strip.(split(strip(line, ['|', ' ']), "|"; keepempty=true))
        length(cells) < 4 && (cells = vcat(cells, fill("", 4 - length(cells))))
        if !seen_header
            seen_header = true
            continue
        end
        all(c -> occursin(r"^-+$", c), cells) && continue
        isempty(cells[1]) && isempty(cells[2]) && continue
        push!(rows, (kind=String(cells[1]), name=String(cells[2]), parent=String(cells[3]), notes=String(cells[4])))
    end
    return rows
end

"""
    check_lab_structure(rows) -> Vector{String}

The problems in `rows`: a missing name, a parent that does not appear earlier
(or appears more than once), and a repeated name under one parent. An empty list means the table can be seeded.
"""
function check_lab_structure(rows)
    problems = String[]
    names = Dict{String,Int}()
    siblings = Set{Tuple{String,String}}()
    for (i, r) in enumerate(rows)
        isempty(r.name) && push!(problems, "row $i: no name")
        if !isempty(r.parent)
            n = get(names, r.parent, 0)
            n == 0 && push!(problems, "row $i ($(r.name)): parent $(r.parent) does not appear earlier")
            n > 1 && push!(problems, "row $i ($(r.name)): parent $(r.parent) is not unique")
        end
        key = (r.parent, r.name)
        key in siblings && push!(problems, "row $i: $(r.name) appears twice under $(isempty(r.parent) ? "the root" : r.parent)")
        push!(siblings, key)
        names[r.name] = get(names, r.name, 0) + 1
    end
    return problems
end

if abspath(PROGRAM_FILE) == @__FILE__
    using CHESSDatabase, CHESSLabConstants
    path = joinpath(@__DIR__, "..", "src", "locations", "lab-structure.md")
    dbpath = get(ARGS, 1, nothing)
    isnothing(dbpath) && error("usage: seed_lab_structure.jl DATABASE [--write]")
    rows = read_lab_structure(path)
    problems = check_lab_structure(rows)
    foreach(p -> println("problem: ", p), problems)
    isempty(problems) || exit(1)
    println(length(rows), " units, no problems")
    if "--write" in ARGS
        isfile(dbpath) || create_db(dbpath)
        connect_SQLite(dbpath)
        made = Dict{String,CHESSCore.Location}()
        for r in rows
            # a registered product (instrument, labware) is built from its product; anything else (Lab, Room, Bench, Shelf, ...) is a generic location
            loc = try
                generate_location(CHESSCore.lookup_product(r.kind), r.name)
            catch e
                e isa CHESSCore.UnknownEntryError || rethrow()
                generate_location(r.name)
            end
            made[r.name] = loc
            isempty(r.parent) || upload(move_into!, made[r.parent], loc)
        end
        println("created ", length(rows), " units in ", dbpath)
    end
end
