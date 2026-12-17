# The tables of the catalog built by ../build_catalog.jl, read from CHESSCore's registries so that they hold what
# the loaded libraries actually define.

using CHESSCore
const Unitful = CHESSCore.Unitful
const CC = CHESSCore

# One row: the cells in column order, the values the global search matches, the origin library and source file.
struct Row
    cells::Vector{Any}
    keys::Vector{String}
    library::String
    file::String
end

struct Table
    id::String
    title::String
    columns::Vector{String}
    rows::Vector{Row}
end

# --- cell text ------------------------------------------------------------------------------------------------

number(x) = isinteger(x) && abs(x) < 1e12 ? string(Int(x)) : string(round(x; sigdigits=6))

cell(::Missing) = ""
cell(::Nothing) = ""
cell(x::AbstractString) = String(x)
cell(x::Symbol) = string(x)
cell(x::Bool) = x ? "yes" : "no"
cell(x::Integer) = x
cell(x::AbstractFloat) = isinteger(x) ? Int(x) : round(x; sigdigits=6)
cell(x::Unitful.Quantity) = number(float(Unitful.ustrip(x))) * " " * string(Unitful.unit(x))
cell(x::AbstractVector) = join((string(cell(v)) for v in x), "; ")
cell(x::Tuple) = join((string(cell(v)) for v in x), " × ")
cell(x::AbstractSet) = cell(sort!(collect(x); by=string))
cell(x::Union{AbstractDict,NamedTuple}) =
    join(("$k: $(cell(v))" for (k, v) in sort!(collect(pairs(x)); by=p -> string(first(p)))), "; ")
cell(x::CC.RegistryEntry) = x.name
# Any other struct shows its fields that have a value.
function cell(x::T) where {T}
    isstructtype(T) && fieldcount(T) > 0 || return string(x)
    join(("$f $(cell(getfield(x, f)))" for f in fieldnames(T) if !ismissing(getfield(x, f)) && f !== :source), ", ")
end

search_keys(values...) = unique!(String[string(v) for v in values if !ismissing(v) && !isnothing(v) && string(v) != ""])

# --- definitions ----------------------------------------------------------------------------------------------

# Every definition in the registry `name`, one per entry and library, as (entry, library, source file).
function definitions(name::Symbol, dirs)
    haskey(CC.registries, name) || return []
    reg = CC.registry(name)
    out = []
    for entry_name in sort!(collect(keys(reg.entries)))
        for (library, entry) in sort!(collect(reg.definitions[entry_name]); by=first)
            file = get(reg.files, (library, entry_name), "")
            if !isempty(file) && haskey(dirs, library)
                file = joinpath(library, relpath(realpath(file), realpath(dirs[library])))
            end
            push!(out, (entry, library, file))
        end
    end
    out
end

# A table with one row per definition. `row` returns the cells after the name and the extra search values.
function entry_table(row, name::Symbol, title, columns, dirs)
    rows = Row[]
    for (e, library, file) in definitions(name, dirs)
        cells, extra = row(e)
        push!(rows, Row(Any[e.name; Any[cell(c) for c in cells]], search_keys(e.name, extra...), library, file))
    end
    Table(string(name), title, ["Name"; columns], rows)
end

# --- chemistry ------------------------------------------------------------------------------------------------

composition_text(c) =
    c.kind === :species ? join(("$(n == 1 ? "" : number(n) * (c.by_mass ? " (mass)" : "") * " ")$s" for (s, n) in c.species), " + ") :
    c.kind === :formula ? c.formula :
    c.kind === :molar_mass ? cell(c.molar_mass) :
    string(c.kind)

# The products of each reagent, from its own file and from the `reagent_products` files of other libraries.
function product_definitions(dirs)
    out = []
    for registry in (:reagents, :reagent_products), (e, library, file) in definitions(registry, dirs), p in e.products
        push!(out, (e.name, p, library, file))
    end
    out
end

function chemistry_tables(dirs)
    products = Dict{String,Vector{CC.ReagentProduct}}()
    for (reagent, p, _, _) in product_definitions(dirs)
        union!(get!(products, reagent, CC.ReagentProduct[]), [p])
    end
    reagent_names = Dict(e.name => e.display_name for (e, _, _) in definitions(:reagents, dirs))

    species = entry_table(:species, "Species", ["Display name", "Charge", "Formula", "Molecular weight", "PubChem ID"], dirs) do e
        mw = CC.molecular_weight(CC.species_value(e))
        chemistry = e.opaque ? "opaque" : e.formula
        [e.display_name, e.charge, chemistry, mw, e.pubchemid], (e.display_name, e.pubchemid)
    end

    reagents = entry_table(:reagents, "Reagents",
            ["Display name", "Phase", "Molecular weight", "Density", "Composition", "PubChem ID", "Catalog numbers"], dirs) do e
        r = CC.reagent_value(CC, e)
        mine = get(products, e.name, CC.ReagentProduct[])
        catalogs = String[p.catalog_number for p in mine if !ismissing(p.catalog_number)]
        [e.display_name, e.phase, CC.molecular_weight(r), e.density, composition_text(e.composition),
         e.composition.pubchemid, catalogs],
        (e.display_name, e.composition.pubchemid, catalogs...)
    end

    product_rows = Row[]
    for (reagent, p, library, file) in product_definitions(dirs)
        display = get(reagent_names, reagent, "")
        push!(product_rows, Row(Any[cell(x) for x in (reagent, display, p.supplier, p.catalog_number, p.product_name,
                                                      p.manufacturer_number, p.grade, p.notes)],
            search_keys(reagent, display, p.catalog_number, p.manufacturer_number, p.product_name), library, file))
    end
    product_table = Table("products", "Reagent products",
        ["Reagent", "Display name", "Supplier", "Catalog number", "Product name", "Manufacturer number", "Grade", "Notes"],
        product_rows)

    acid_rows = Row[]
    for (e, library, file) in definitions(:reagents, dirs)
        a = e.acid_base
        ismissing(a) && continue
        push!(acid_rows, Row(Any[e.name, e.display_name, join(a.species, " → "), join(number.(a.pka), ", ")],
            search_keys(e.name, e.display_name), library, file))
    end
    acid_table = Table("acid_base", "Acid/base systems",
        ["Reagent", "Display name", "Species (protonated → deprotonated)", "pKa"], acid_rows)

    recipes = entry_table(:recipes, "Recipes", ["Description", "Ingredients", "Final volume", "Template"], dirs) do e
        ingredients = join(("$(i.name) $(cell(i.amount))$(i.kind === :reagent ? "" : " ($(i.kind))")" for i in e.ingredients), "\n")
        volume = ismissing(e.final_volume) ? "" : "$(cell(e.final_volume.volume)) with $(e.final_volume.diluent)"
        template = join(("$(t.step): $(join(t.ingredients, ", "))$(ismissing(t.note) ? "" : " ($(t.note))")" for t in e.template), "\n")
        [e.description, ingredients, volume, template], ()
    end

    [species, reagents, product_table, acid_table, recipes]
end

# --- labware and instruments ----------------------------------------------------------------------------------

vendor_columns = ["Vendor", "Catalog number", "Product name", "Manufacturer number"]
vendor_cells(e) = [e.vendor, e.catalog_number, e.product_name, e.manufacturer_number]
vendor_keys(e) = (e.catalog_number, e.product_name, e.manufacturer_number)

slot_text(slots) = join((s.name * (isempty(s.accepts) ? "" : " (accepts $(join(s.accepts, ", ")))") for s in slots), "; ")

function hardware_tables(dirs)
    materials = entry_table(:materials, "Materials",
            ["Description", "Max temperature", "Min temperature", "UV cutoff"], dirs) do e
        [e.description, e.max_temperature, e.min_temperature, e.short_wavelength_cutoff], ()
    end
    interfaces = entry_table(:interfaces, "Interfaces", ["Description", "Predicate", "Parameters"], dirs) do e
        [e.description, e.predicate, e.parameters], ()
    end
    labware = entry_table(:labware, "Labware",
            [vendor_columns; "Well capacity"; "Working volume"; "Slots"; "Interfaces"; "Materials"; "Sterile"; "Notes"], dirs) do e
        capacity = ismissing(e.well) ? missing : e.well.capacity
        working = ismissing(e.well) ? missing : e.well.working_volume
        parts = join(("$part: $(m.material.name)" for (part, m) in sort!(collect(e.materials); by=first)), "; ")
        [vendor_cells(e); capacity; working; length(e.slots); e.interfaces; parts; e.sterile; e.notes], vendor_keys(e)
    end
    heads = entry_table(:heads, "Heads", [vendor_columns; "Interfaces"; "Capabilities"; "Notes"], dirs) do e
        [vendor_cells(e); e.interfaces; join(sort!(string.(collect(keys(e.facets)))), ", "); e.notes], vendor_keys(e)
    end
    instruments = entry_table(:instruments, "Instruments",
            [vendor_columns; "Slots"; "Fixed heads"; "Capabilities"; "Notes"], dirs) do e
        fixed = join(("$slot: $(h.name)" for (slot, h) in sort!(collect(e.fixed_heads); by=first)), "; ")
        [vendor_cells(e); slot_text(e.slots); fixed; join(sort!(string.(collect(keys(e.facets)))), ", "); e.notes],
        vendor_keys(e)
    end
    [materials, interfaces, labware, heads, instruments]
end

# --- organisms ------------------------------------------------------------------------------------------------

marker_text(markers) = join(("$(m.confers)$(ismissing(m.concentration) ? "" : " $(cell(m.concentration))") ($(m.location))"
                             for m in markers), "; ")
property_text(properties) = join(("$k: $(cell(p.value))" for (k, p) in sort!(collect(properties); by=p -> string(first(p)))), "; ")

function organism_tables(dirs)
    scientific = Dict(e.name => e.scientific_name for (e, _, _) in definitions(:taxa, dirs))
    taxa = entry_table(:taxa, "Taxa", ["Scientific name", "NCBI taxon ID", "GTDB name", "Properties"], dirs) do e
        [e.scientific_name, e.ncbi_taxon_id, e.gtdb_name, property_text(e.properties)], (e.scientific_name, e.ncbi_taxon_id)
    end
    strains = entry_table(:strains, "Strains", ["Display name", "Taxon", "Scientific name", "Parent", "Aliases",
            "Genotype", "Constructs", "Markers", "Creator", "Source", "Properties", "Notes"], dirs) do e
        aliases = join(("$(a.kind) $(a.value)" for a in e.aliases), "; ")
        name = get(scientific, e.taxon, "")
        [e.display_name, e.taxon, name, e.parent, aliases, e.genotype, e.constructs, marker_text(e.markers), e.creator,
         e.source, property_text(e.properties), e.notes],
        (e.display_name, name, (a.value for a in e.aliases)..., ("$(a.kind) $(a.value)" for a in e.aliases)...)
    end
    constructs = entry_table(:constructs, "Constructs",
            ["Kind", "Parent", "Origin", "Host range", "Markers", "Sequence", "Notes"], dirs) do e
        sequence = ismissing(e.sequence) ? missing : "$(length(e.sequence)) characters"
        [e.kind, e.parent, e.origin, e.host_range, marker_text(e.markers), sequence, e.notes], ()
    end
    [taxa, strains, constructs]
end

# --- instrument configurations and Pourfecto ------------------------------------------------------------------

function pourfecto_tables(dirs)
    configurations = entry_table(:configurations, "Instrument configurations", ["Description", "Instrument", "Installed"], dirs) do e
        installed = join(("$(i.slot): $(i.product.name)" for i in e.installed), "\n")
        [e.description, e.instrument.name, installed], ()
    end
    entries = entry_table(:labware_entries, "Pourfecto labware entries",
            ["Description", "Instrument model", "Labware", "Aspirate", "Dispense"], dirs) do e
        use(d) = ismissing(d) ? missing : string(d.archetype)
        [e.description, e.model, e.labware.name, use(e.aspirate), use(e.dispense)], ()
    end
    plate_names = entry_table(:plate_names, "Plate names", ["Description", "Names"], dirs) do e
        [e.description, join(("$k: $v" for (k, v) in sort!(collect(e.names); by=first)), "\n")], values(e.names)
    end
    decks = entry_table(:pourfecto_decks, "Pourfecto decks",
            ["Description", "Configuration", "Deck size", "Positions", "Reserved"], dirs) do e
        positions = join(("$(p.name) [$(join(p.slots, ", "))] $(p.role)$(p.kind === :empty ? ", empty" : "")" for p in e.positions), "\n")
        reserved = join(("$(r.name): $(r.labware) in $(r.position) slot $(r.slot)" for r in e.reserved), "\n")
        [e.description, e.configuration.name, e.deck_size, positions, reserved], ()
    end
    settings = entry_table(:pourfecto_settings, "Pourfecto settings", ["Description", "Deck", "Plate names", "Settings"], dirs) do e
        [e.description, e.deck.name, ismissing(e.plate_names) ? missing : e.plate_names.name, e.settings], ()
    end
    [configurations, entries, plate_names, decks, settings]
end

# Any registry that no table above covers, such as one a later package defines, lists its entries' fields.
function other_tables(dirs, covered)
    tables = Table[]
    for name in CC.registry_order
        name in covered && continue
        E = CC.entry_type(CC.registry(name))
        fields = [f for f in fieldnames(E) if f !== :name]
        t = entry_table(name, string(name), string.(fields), dirs) do e
            [getfield(e, f) for f in fields], ()
        end
        isempty(t.rows) || push!(tables, t)
    end
    tables
end

function catalog_tables(dirs::Dict{String,String})
    tables = vcat(chemistry_tables(dirs), hardware_tables(dirs), organism_tables(dirs), pourfecto_tables(dirs))
    covered = Set(Symbol.([t.id for t in tables]))
    push!(covered, :reagent_products) # listed in the reagent products table
    vcat(tables, other_tables(dirs, covered))
end

# --- HTML -----------------------------------------------------------------------------------------------------

json(x::AbstractString) = "\"" * escape_json(x) * "\""
json(x::Real) = isfinite(x) ? string(x) : json(string(x))
json(x::AbstractVector) = "[" * join((json(v) for v in x), ",") * "]"
json(x::Row) = json(Any[x.cells, x.keys, x.library, x.file])
json(x::Table) = "{\"id\":$(json(x.id)),\"title\":$(json(x.title)),\"columns\":$(json(x.columns)),\"rows\":$(json(x.rows))}"

# Also escapes "<" so that no data can close the script element that holds it.
function escape_json(s::AbstractString)
    io = IOBuffer()
    for c in s
        c == '"' ? print(io, "\\\"") :
        c == '\\' ? print(io, "\\\\") :
        c == '\n' ? print(io, "\\n") :
        c < ' ' || c == '<' ? print(io, "\\u", string(UInt16(c); base=16, pad=4)) :
        print(io, c)
    end
    String(take!(io))
end

# Write the standalone page, or, if `path` ends in ".js", only the script that holds the data, for a page that
# loads catalog.js itself.
function write_catalog(path, tables, libraries)
    loaded = Dict(l.name => l for l in CC.loaded_libraries())
    version(n) = haskey(loaded, n) ? "$n $(something(loaded[n].version, "")) ($(first(loaded[n].hash, 8)))" : n
    data = "window.CHESS_CATALOG = {\"libraries\":$(json([version(n) for n in libraries])),\"tables\":$(json(tables))};\n"
    asset(name) = read(joinpath(@__DIR__, name), String)
    page = endswith(path, ".js") ? data :
        replace(asset("template.html"), "__CATALOG_CSS__" => asset("catalog.css"), "__CATALOG_DATA__" => data,
                "__CATALOG_JS__" => asset("catalog.js"))
    mkpath(dirname(path))
    write(path, page)
end
