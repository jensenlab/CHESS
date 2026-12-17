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
end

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
    else
        kind === nothing || problem!(r, "kind", "use strain, reagent or product")
        FileChange[]
    end
    kind in ("strain", "reagent", "product") && unused!(r)
    isempty(r.problems) || throw(AuthoringError(r.problems))
    for c in changes
        c.new && isfile(joinpath(library, c.path)) && push!(r.problems, "$(c.path) already exists")
    end
    isempty(r.problems) || throw(AuthoringError(r.problems))
    changes
end

# The token names exactly these files, so that what is merged is what was confirmed.
token(changes) = bytes2hex(sha256(join(("$(c.path)\0$(c.content)" for c in changes), "\0")))[1:16]

# The confirmation text, built from the files to be written.
function summary_text(changes)
    io = IOBuffer()
    for c in changes
        println(io, c.new ? "New file " : "Changed file ", c.path, ":")
        for line in split(rstrip(c.content), '\n')
            println(io, "    ", line)
        end
        println(io)
    end
    String(take!(io))
end
