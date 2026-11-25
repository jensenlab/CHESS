# Apply PubChem ID decisions to the species files of CHESSLabConstants (`library/species/<label>.toml`).
#
#   julia --project=CHESSLabConstants CHESSLabConstants/tools/apply_species_cids.jl decisions.csv            # dry run
#   julia --project=CHESSLabConstants CHESSLabConstants/tools/apply_species_cids.jl decisions.csv --write    # edit the files
#   julia --project=CHESSLabConstants CHESSLabConstants/tools/apply_species_cids.jl decisions.csv --write --audit
#
# `decisions.csv` has a header row and the columns `label`, `decision`, and `cid` (other columns are
# ignored), for example the review sheet saved as CSV. A row with the decision `cid` adds its `cid` to the species
# file as `pubchemid`. Any other decision leaves the file alone. A file that already carries a PubChem ID is never
# changed: the script reports it instead.
#
# `--audit` runs `audit_pubchem` on the species that were changed (it asks PubChem for each distinct ID, paced
# by the audit) and prints every finding above information level. Run it before keeping the edit.

const PUBCHEMID_LINE = r"^pubchemid\s*=\s*(?<cid>\d+)"m

"""
    add_cid(text, cid)

The text of a species file with `pubchemid = cid` added as its last entry. Returns `:has_cid` if it already carries
an ID.
"""
function add_cid(text::AbstractString, cid::Integer)
    occursin(PUBCHEMID_LINE, text) && return :has_cid
    return string(rstrip(text, ['\n', '\r']), "\npubchemid = ", cid, "\n")
end

# The fields of a CSV text: fields may be quoted, a quoted field may hold commas, doubled quotes, and newlines.
function parse_csv(text::AbstractString)
    rows = Vector{Vector{String}}()
    row, field, quoted, i = String[], IOBuffer(), false, 1
    chars = collect(text)
    function end_row!()
        push!(row, String(take!(field)))
        !(length(row) == 1 && isempty(row[1])) && push!(rows, row)
        row = String[]
    end
    while i <= length(chars)
        c = chars[i]
        if quoted
            if c == '"' && i < length(chars) && chars[i+1] == '"'
                print(field, '"'); i += 1
            elseif c == '"'
                quoted = false
            else
                print(field, c)
            end
        elseif c == '"'
            quoted = true
        elseif c == ','
            push!(row, String(take!(field)))
        elseif c == '\n' || c == '\r'
            c == '\r' && i < length(chars) && chars[i+1] == '\n' && (i += 1)
            end_row!()
        else
            print(field, c)
        end
        i += 1
    end
    (position(field) > 0 || !isempty(row)) && end_row!()
    return rows
end

function read_decisions(path::AbstractString)
    rows = parse_csv(read(path, String))
    isempty(rows) && error("$path is empty")
    header = rows[1]
    function col(name)
        i = findfirst(==(name), header)
        i === nothing && error("$path has no \"$name\" column")
        return i
    end
    labels, decisions, cids = col("label"), col("decision"), col("cid")
    out = Dict{String,Int}()
    for (n, row) in enumerate(rows[2:end])
        length(row) >= max(labels, decisions, cids) || continue
        strip(row[decisions]) == "cid" || continue
        label, text = strip(row[labels]), strip(row[cids])
        id = tryparse(Int, replace(text, r"\.0$" => "")) # a spreadsheet may write 594 as 594.0
        (id === nothing || id <= 0) && error("row $(n + 1): the decision for \"$label\" is cid but the cid \"$text\" is not a positive integer")
        haskey(out, label) && error("the label \"$label\" appears twice")
        out[label] = id
    end
    return out
end

function apply_decisions(decisions::Dict{String,Int}, dir::AbstractString; write::Bool)
    changed = String[]
    for (label, cid) in sort!(collect(decisions))
        file = joinpath(dir, label * ".toml")
        if !isfile(file)
            println("missing ", label, ": no species file ", file)
            continue
        end
        text = read(file, String)
        new = add_cid(text, cid)
        if new === :has_cid
            println("kept   ", label, ": already has a PubChem ID (", match(PUBCHEMID_LINE, text)[:cid], ")")
        else
            println("add    ", label, " pubchemid = ", cid)
            write && Base.write(file, new)
            push!(changed, label)
        end
    end
    return changed
end

function main(args)
    isempty(args) && error("usage: apply_species_cids.jl decisions.csv [--write] [--audit]")
    decisions = read_decisions(args[1])
    write = "--write" in args
    changed = apply_decisions(decisions, joinpath(@__DIR__, "..", "library", "species"); write)
    println(length(changed), " species ", write ? "changed" : "would change (dry run; add --write to edit the files)")
    if "--audit" in args
        write || println("(the audit reads the files as they are, so it needs --write)")
        @eval using CHESSLabConstants, CHESSCore
        found = Base.invokelatest() do
            species = [Symbol(l) => getfield(CHESSLabConstants, Symbol(l)) for l in changed]
            CHESSLabConstants.audit_pubchem(species; include_info=false)
        end
        println(isempty(found) ? "audit: no findings" : found)
    end
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    main(ARGS)
end
