# From a spec to the files it writes. Only the conventions of new entries are checked here; CHESSCore checks the rest
# when the library loads.

"""
    FileChange(path, content, new)

One data file of an addition: `path` relative to the library package, the full `content` to write, and whether the
file does not exist yet.
"""
struct FileChange
    path::String
    content::String
    new::Bool
    before::String # the content a changed file had
end
FileChange(path, content, new) = FileChange(path, content, new, "")

# Collects every problem of a spec, so that all can be asked for at once.
struct Reader
    table::AbstractDict
    where::String
    problems::Vector{String}
    used::Set{String}
end
Reader(table, where, problems) = Reader(table, where, problems, Set{String}())

label(r::Reader, key) = isempty(r.where) ? key : "$(r.where).$key"
problem!(r::Reader, key, text) = (push!(r.problems, "$(label(r, key)): $text"); nothing)

function get_value(r::Reader, key, T=String; required=false)
    push!(r.used, key)
    v = get(r.table, key, nothing)
    if !present(v)
        required && problem!(r, key, "required")
        return nothing
    end
    v isa T || return problem!(r, key, "expected $(T), got $(repr(v))")
    v
end

function subtables(r::Reader, key)
    list = get_value(r, key, AbstractVector)
    list === nothing && return Reader[]
    out = Reader[]
    for (i, t) in enumerate(list)
        t isa AbstractDict ? push!(out, Reader(t, label(r, "$key[$i]"), r.problems)) : problem!(r, "$key[$i]", "expected a table")
    end
    out
end

function subtable(r::Reader, key; required=false)
    t = get_value(r, key, AbstractDict; required)
    t === nothing ? nothing : Reader(t, label(r, key), r.problems)
end

# Reports keys that nothing read, such as a misspelled field.
function unused!(r::Reader)
    foreach(k -> problem!(r, k, "unknown field"), sort!(collect(setdiff(String.(keys(r.table)), r.used))))
end

const name_pattern = r"^[\p{L}\p{N}_⁺⁻²³⁴]+$"

function entry_name(r::Reader, key="name")
    n = get_value(r, key; required=true)
    n === nothing && return nothing
    occursin(name_pattern, n) || return problem!(r, key, "use only letters, digits and underscores (ions may end in a charge)")
    n
end

# A source table, as CHESSCore reads it.
function source_fields(r::Reader)
    s = subtable(r, "source"; required=true)
    s === nothing && return nothing
    kind = get_value(s, "kind"; required=true)
    out = if kind == "document"
        fields("kind" => kind, "document" => get_value(s, "document"; required=true),
               "revision" => get_value(s, "revision"; required=true))
    elseif kind == "measured"
        by = get_value(s, "by"; required=true)
        date = get_value(s, "date"; required=true)
        day = date === nothing ? nothing : tryparse(Dates.Date, date)
        date !== nothing && day === nothing && problem!(s, "date", "write the date as 2026-03-01")
        fields("kind" => kind, "by" => by, "date" => day)
    elseif kind == "estimate"
        fields("kind" => kind, "origin" => get_value(s, "origin"; required=true))
    else
        kind === nothing || problem!(s, "kind", "use document, measured or estimate")
        Fields()
    end
    unused!(s)
    out
end

function marker_sections(r::Reader)
    map(subtables(r, "markers")) do m
        out = "[[marker]]" => fields("confers" => get_value(m, "confers"; required=true),
                                     "concentration" => get_value(m, "concentration"),
                                     "location" => get_value(m, "location"))
        unused!(m)
        out
    end
end

header_comment(r::Reader) = "Added by $(something(get_value(r, "added_by"; required=true), "?"))."

new_file(dir, name, content) = FileChange(joinpath("library", dir, "$name.toml"), content, true)

# --- strains ----------------------------------------------------------------------------------------------------

function taxon_file(t::Reader, header)
    name = entry_name(t)
    id = get_value(t, "ncbi_taxon_id", Integer)
    content = render([header], fields("scientific_name" => get_value(t, "scientific_name"; required=true),
                                      "ncbi_taxon_id" => id, "gtdb_name" => get_value(t, "gtdb_name")))
    unused!(t)
    new_file("taxa", name, content)
end

function construct_file(c::Reader, header)
    name = entry_name(c)
    top = fields("kind" => get_value(c, "construct_kind"; required=true), "parent" => get_value(c, "parent"),
                 "origin" => get_value(c, "origin"), "host_range" => get_value(c, "host_range"),
                 "sequence" => get_value(c, "sequence"), "notes" => get_value(c, "notes"))
    sections = marker_sections(c)
    unused!(c)
    new_file("constructs", name, render([header], top, sections))
end

function strain_files(r::Reader)
    header = header_comment(r)
    name = entry_name(r)
    level = subtable(r, "biosafety_level"; required=true)
    property = Pair{String,Fields}[]
    if level !== nothing
        value = get_value(level, "value", Integer; required=true)
        value === nothing || 1 <= value <= 4 || problem!(level, "value", "must be 1 to 4")
        src = source_fields(level)
        unused!(level)
        push!(property, "[properties.biosafety_level]" => fields("value" => value))
        push!(property, "[properties.biosafety_level.source]" => something(src, Fields()))
    end
    aliases = map(subtables(r, "aliases")) do a
        out = "[[alias]]" => fields("kind" => get_value(a, "kind"; required=true),
                                    "value" => get_value(a, "value"; required=true))
        unused!(a)
        out
    end
    top = fields("display_name" => get_value(r, "display_name"; required=true),
                 "taxon" => get_value(r, "taxon"; required=true),
                 "parent" => get_value(r, "parent"), "genotype" => get_value(r, "genotype"),
                 "constructs" => get_value(r, "constructs", AbstractVector),
                 "creator" => get_value(r, "creator"; required=true),
                 "source" => get_value(r, "source"; required=true), "notes" => get_value(r, "notes"))
    markers = marker_sections(r)
    changes = FileChange[]
    taxon = subtable(r, "new_taxon")
    taxon === nothing || push!(changes, taxon_file(taxon, header))
    for c in subtables(r, "new_constructs")
        push!(changes, construct_file(c, header))
    end
    push!(changes, new_file("strains", name, render([header], top, vcat(aliases, markers, property))))
    changes
end

# --- reagents and products --------------------------------------------------------------------------------------

function product_fields(p::Reader)
    out = fields("supplier" => get_value(p, "supplier"; required=true),
                 (k => get_value(p, k) for k in ("catalog_number", "product_name", "manufacturer_number", "grade", "notes"))...)
    unused!(p)
    out
end

function species_file(s::Reader, header)
    name = entry_name(s)
    opaque = get_value(s, "opaque", Bool)
    formula = get_value(s, "formula")
    molar_mass = get_value(s, "molar_mass")
    formula === nothing && molar_mass === nothing && opaque !== true &&
        problem!(s, "formula", "give a formula, a molar_mass or opaque")
    top = fields("display_name" => get_value(s, "display_name"; required=true),
                 "charge" => get_value(s, "charge", Integer; required=true), "formula" => formula,
                 "molar_mass" => molar_mass, "opaque" => opaque, "pubchemid" => get_value(s, "pubchemid", Integer))
    unused!(s)
    new_file("species", name, render([header], top))
end

function composition_fields(c::Reader)
    terms = map(subtables(c, "species")) do t
        out = fields("name" => get_value(t, "name"; required=true),
                     "coefficient" => get_value(t, "coefficient", Real; required=true))
        unused!(t)
        out
    end
    out = fields("formula" => get_value(c, "formula"), "opaque" => get_value(c, "opaque", Bool),
                 "molar_mass" => get_value(c, "molar_mass"), "pubchemid" => get_value(c, "pubchemid", Integer),
                 "by_mass" => get_value(c, "by_mass", Bool),
                 "store_molar_mass" => get_value(c, "store_molar_mass", Bool),
                 "species" => Any[t for t in terms])
    unused!(c)
    out
end

function reagent_files(r::Reader)
    header = header_comment(r)
    name = entry_name(r)
    evidence = get_value(r, "evidence", AbstractVector; required=true)
    top = fields("display_name" => get_value(r, "display_name"; required=true),
                 "phase" => get_value(r, "phase"; required=true), "density" => get_value(r, "density"))
    sections = Pair{String,Fields}[]
    composition = subtable(r, "composition")
    composition === nothing || push!(sections, "[composition]" => composition_fields(composition))
    products = subtables(r, "products")
    isempty(products) && problem!(r, "products", "list at least one product with its supplier")
    foreach(p -> push!(sections, "[[product]]" => product_fields(p)), products)
    acid_base = subtable(r, "acid_base")
    if acid_base !== nothing
        push!(sections, "[acid_base]" => fields("species" => get_value(acid_base, "species", AbstractVector; required=true),
                                                "pka" => get_value(acid_base, "pka", AbstractVector; required=true)))
        unused!(acid_base)
    end
    changes = FileChange[species_file(s, header) for s in subtables(r, "new_species")]
    comments = vcat([header], String[string(e) for e in something(evidence, [])])
    push!(changes, new_file("reagents", name, render(comments, top, sections)))
    changes
end

# Products of a reagent that exists: added to its file if the library has it, and otherwise to the library's
# `reagent_products` file for it.
function product_files(r::Reader, library::AbstractString)
    header = header_comment(r)
    reagent = entry_name(r, "reagent")
    products = subtables(r, "products")
    isempty(products) && problem!(r, "products", "list at least one product")
    blocks = [render(String[], Fields(), ["[[product]]" => product_fields(p)]) for p in products]
    reagent === nothing && return FileChange[]
    own = joinpath("library", "reagents", "$reagent.toml")
    path = isfile(joinpath(library, own)) ? own : joinpath("library", "reagent_products", "$reagent.toml")
    existed = isfile(joinpath(library, path))
    content = existed ? rstrip(read(joinpath(library, path), String)) * "\n" : "# $header\n"
    existed && (content *= "\n# $header")
    content *= join(blocks)
    [FileChange(path, content, !existed)]
end

# --- labware entries of an instrument model ----------------------------------------------------------------------

function direction_fields(r::Reader, key)
    t = subtable(r, key)
    t === nothing && return nothing
    archetype = get_value(t, "archetype"; required=true)
    archetype === nothing || archetype in ("sliding_window", "blanket") ||
        problem!(t, "archetype", "use sliding_window or blanket")
    out = fields("archetype" => archetype)
    if archetype == "sliding_window"
        append!(out, fields("v_spacing" => get_value(t, "v_spacing", Integer), "h_spacing" => get_value(t, "h_spacing", Integer),
                            "v_out" => get_value(t, "v_out", Bool), "h_out" => get_value(t, "h_out", Bool)))
    end
    append!(out, fields("height" => get_value(t, "height")))
    unused!(t)
    out
end

# An instrument model opts in a labware with an entry. It is used only after a person has confirmed that it works
# on the instrument, and the person is the `by` of the entry's source.
function labware_entry_files(r::Reader)
    header = header_comment(r)
    model = get_value(r, "model"; required=true)
    labware = get_value(r, "labware"; required=true)
    description = get_value(r, "description"; required=true)
    aspirate = direction_fields(r, "aspirate")
    dispense = direction_fields(r, "dispense")
    aspirate === nothing && dispense === nothing && problem!(r, "aspirate", "give how the instrument aspirates or dispenses with this labware")
    src = source_fields(r)
    if src !== nothing
        kind = Dict(src)["kind"]
        kind == "estimate" && problem!(r, "source", "an entry is used only after a person has confirmed on the instrument that it works: " *
                                                    "give who tested it and when (kind measured), or the document that states it")
    end
    (model === nothing || labware === nothing) && return FileChange[]
    for (key, value) in ("model" => model, "labware" => labware)
        occursin(name_pattern, value) || problem!(r, key, "use only letters, digits and underscores")
    end
    sections = Pair{String,Fields}[]
    aspirate === nothing || push!(sections, "[aspirate]" => aspirate)
    dispense === nothing || push!(sections, "[dispense]" => dispense)
    push!(sections, "[source]" => something(src, Fields()))
    top = fields("description" => description, "model" => model, "labware" => labware)
    [new_file("labware_entries", "$(model)_$(labware)", render([header], top, sections))]
end

# --- corrections ------------------------------------------------------------------------------------------------

# --- products, instruments and configurations ---------------------------------------------------------------------

# Where each kind of file goes. The fields are the ones of the data file ([`CHESSCore`] reads and checks them when the
# library loads), so the spec holds them as they are written there.
const data_directories = Dict("labware" => "labware", "instrument" => "instruments", "configuration" => "configurations",
                              "head" => "heads")

function data_files(r::Reader, kind)
    header = header_comment(r)
    name = entry_name(r)
    data = get_value(r, "data", AbstractDict; required=true)
    name === nothing || data === nothing || haskey(data, "name") && problem!(r, "data", "the name is the file's name: leave `name` out")
    data === nothing && return FileChange[]
    for key in ("vendor", "catalog_number", "product_name")
        kind in ("labware", "instrument") && !haskey(data, key) && problem!(r, "data", "give `$key`")
    end
    kind == "configuration" && !haskey(data, "instrument") && problem!(r, "data", "give `instrument`")
    name === nothing && return FileChange[]
    [new_file(data_directories[kind], name, data_toml([header], data))]
end

const correctable = ("species", "reagents", "strains", "taxa", "constructs")

const section_line = r"^\s*(\[\[?)\s*([^\]]+?)\s*\]\]?\s*(#.*)?$"
const key_line = r"^\s*([A-Za-z0-9_-]+|\"[^\"]+\")\s*="

# The last line of the value that starts at line `i`: a list or table spread over several lines ends at the line
# where its brackets close.
function value_end(lines, i)
    depth = 0
    for j in i:length(lines)
        text = replace(lines[j], r"\"(?:[^\"\\]|\\.)*\"" => "\"\"", r"#.*$" => "")
        j == i && (text = split(text, '='; limit=2)[end])
        depth += count(c -> c in "[{", text) - count(c -> c in "]}", text)
        depth <= 0 && return j
    end
    length(lines)
end

# Where each line of a data file belongs: the section it is in ("" before the first header), and whether that
# section is a list of tables.
function line_sections(lines)
    out = Tuple{String,Bool}[]
    current = ("", false)
    i = 1
    while i <= length(lines)
        m = match(section_line, lines[i])
        if m !== nothing && !occursin(key_line, lines[i])
            current = (String(m[2]), m[1] == "[[")
        end
        stop = occursin(key_line, lines[i]) ? value_end(lines, i) : i
        for _ in i:stop
            push!(out, current)
        end
        i = stop + 1
    end
    out
end

# `text` with the fields in `set` (dotted paths such as "composition.pubchemid" to values) written and the paths in
# `unset` removed. Lines that are not touched stay as they are, comments and unknown fields included.
function edit_toml(text, set, unset, problems)
    lines = String.(split(rstrip(text), '\n'))
    for (path, value) in vcat([(p, v) for (p, v) in set], [(p, missing) for p in unset])
        parts = split(path, '.')
        section, key = join(parts[1:end-1], '.'), String(parts[end])
        placed = line_sections(lines)
        if any(w -> w[1] == section && w[2], placed)
            problem_text!(problems, path, "is in a list of tables; edit it by hand")
            continue
        end
        found = findfirst(i -> placed[i][1] == section && (m = match(key_line, lines[i])) !== nothing &&
                               strip(m[1], '"') == key, eachindex(lines))
        if value === missing
            found === nothing ? problem_text!(problems, path, "is not in the file") :
                deleteat!(lines, found:value_end(lines, found))
            continue
        end
        new = "$(tomlkey(key)) = $(tomlvalue(value))"
        if found !== nothing
            splice!(lines, found:value_end(lines, found), [new])
        elseif any(w -> w[1] == section, placed)
            idxs = [i for i in eachindex(lines) if placed[i][1] == section]
            code(i) = !isempty(strip(lines[i])) && !startswith(strip(lines[i]), "#") && !occursin(section_line, lines[i])
            at = something(findlast(code, idxs), findlast(i -> !isempty(strip(lines[i])), idxs), 0)
            insert!(lines, at == 0 ? first(idxs) : idxs[at] + 1, new)
        elseif isempty(section)
            first_section = findfirst(l -> occursin(section_line, l) && !occursin(key_line, l), lines)
            insert!(lines, first_section === nothing ? length(lines) + 1 : first_section, new)
        else
            append!(lines, ["", "[$section]", new])
        end
    end
    join(lines, '\n') * "\n"
end

problem_text!(problems, path, text) = (push!(problems, "$path: $text"); nothing)

function correction_files(r::Reader, library::AbstractString)
    by = get_value(r, "added_by"; required=true)
    reason = get_value(r, "reason"; required=true)
    group = get_value(r, "entry"; required=true)
    group === nothing || group in correctable || problem!(r, "entry", "use one of $(join(correctable, ", "))")
    name = entry_name(r)
    set = get_value(r, "set", AbstractDict)
    unset = something(get_value(r, "unset", AbstractVector), String[])
    set === nothing && isempty(unset) && problem!(r, "set", "give the fields to change in set or unset")
    any(p -> p == "name" || p == "display_name" && group == "strains", vcat(collect(keys(something(set, Dict()))), unset)) &&
        problem!(r, "set", "a name is changed by the maintainer, not through a correction")
    (group === nothing || name === nothing || !(group in correctable)) && return FileChange[]
    path = joinpath("library", group, "$name.toml")
    isfile(joinpath(library, path)) || (problem!(r, "name", "there is no $group entry $name in this library"); return FileChange[])
    old = read(joinpath(library, path), String)
    problems = String[]
    new = edit_toml(old, [String(k) => v for (k, v) in something(set, Dict())], String.(unset), problems)
    foreach(p -> problem!(r, "set", p), problems)
    new == rstrip(old) * "\n" && isempty(problems) && problem!(r, "set", "nothing changes")
    # the correction is recorded after the comments at the top of the file
    lines = split(chomp(new), '\n')
    at = something(findfirst(l -> !startswith(l, "#"), lines), length(lines) + 1)
    insert!(lines, at, "# Corrected by $by: $reason")
    isempty(r.problems) ? [FileChange(path, join(lines, '\n') * "\n", false, old)] : FileChange[]
end

"""
    file_changes(spec, library)

The files that `spec` writes into the library package at `library`. Throws [`AuthoringError`](@ref) listing every
missing or malformed field.
"""
function file_changes(spec::AbstractDict, library::AbstractString)
    r = Reader(spec, "", String[])
    kind = get_value(r, "kind"; required=true)
    get_value(r, "not_a_duplicate") # read by `preview`
    changes = if kind == "strain"
        strain_files(r)
    elseif kind == "reagent"
        reagent_files(r)
    elseif kind == "product"
        product_files(r, library)
    elseif kind == "correction"
        correction_files(r, library)
    elseif kind == "labware_entry"
        labware_entry_files(r)
    elseif kind in keys(data_directories)
        data_files(r, kind)
    else
        kind === nothing || problem!(r, "kind", "use strain, reagent, product, correction, labware_entry, labware, instrument, configuration or head")
        FileChange[]
    end
    (kind in ("strain", "reagent", "product", "correction", "labware_entry") || kind in keys(data_directories)) && unused!(r)
    isempty(r.problems) || throw(AuthoringError(r.problems))
    for c in changes
        c.new && isfile(joinpath(library, c.path)) && push!(r.problems, "$(c.path) already exists")
    end
    isempty(r.problems) || throw(AuthoringError(r.problems))
    changes
end

# The token names exactly these files, so that what is merged is what was confirmed.
token(changes) = bytes2hex(sha256(join(("$(c.path)\0$(c.content)" for c in changes), "\0")))[1:16]

# The confirmation text, built from the files to be written. A changed file shows the lines it loses and gains.
function summary_text(changes)
    io = IOBuffer()
    for c in changes
        println(io, c.new ? "New file " : "Changed file ", c.path, ":")
        if c.new || isempty(c.before)
            for line in split(rstrip(c.content), '\n')
                println(io, "    ", line)
            end
        else
            was, now = split(rstrip(c.before), '\n'), split(rstrip(c.content), '\n')
            foreach(l -> l in now || println(io, "  - ", l), was)
            foreach(l -> l in was || println(io, "  + ", l), now)
        end
        println(io)
    end
    String(take!(io))
end
