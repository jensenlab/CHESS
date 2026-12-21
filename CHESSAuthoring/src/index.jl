# Included by worker.jl. What the loaded libraries hold, one record per entry and defining library. Written without
# a JSON package, so that the library's environment needs nothing beyond its own dependencies.

using CHESSCore

function records(name)
    haskey(CHESSCore.registries, name) || return []
    reg = CHESSCore.registry(name)
    [(entry, library) for (n, definitions) in reg.definitions for (library, entry) in definitions]
end

text(x) = ismissing(x) ? nothing : x
products(list) = [Dict("supplier" => p.supplier, "catalog_number" => text(p.catalog_number)) for p in list]

function index_entries()
    out = Dict{String,Any}[]
    add(kind, e, library; extra...) = push!(out, Dict{String,Any}("kind" => kind, "name" => e.name,
        "library" => library, (string(k) => v for (k, v) in extra)...))
    for (e, l) in records(:species)
        add("species", e, l; display_name=e.display_name, charge=e.charge, pubchemid=text(e.pubchemid))
    end
    for (e, l) in records(:reagents)
        add("reagents", e, l; display_name=e.display_name, pubchemid=text(e.composition.pubchemid),
            products=products(e.products))
    end
    for (e, l) in records(:reagent_products)
        add("reagent_products", e, l; products=products(e.products))
    end
    for (e, l) in records(:strains)
        level = get(e.properties, :biosafety_level, nothing)
        add("strains", e, l; display_name=e.display_name, taxon=e.taxon, aliases=[a.value for a in e.aliases],
            biosafety_level=level === nothing ? nothing : level.value)
    end
    for (e, l) in records(:labware_entries)
        add("labware_entries", e, l)
    end
    for (kind, key) in ("labware" => :labware, "instruments" => :instruments, "configurations" => :configurations, "heads" => :heads)
        for (e, l) in records(key)
            add(kind, e, l; vendor=hasproperty(e, :vendor) ? text(e.vendor) : nothing,
                catalog_number=hasproperty(e, :catalog_number) ? text(e.catalog_number) : nothing)
        end
    end
    for (e, l) in records(:taxa)
        add("taxa", e, l; display_name=e.scientific_name)
    end
    for (e, l) in records(:constructs)
        add("constructs", e, l)
    end
    out
end

to_json(::Nothing) = "null"
to_json(x::Union{Bool,Integer}) = string(x)
to_json(x::AbstractString) = "\"" * join(c == '"' ? "\\\"" : c == '\\' ? "\\\\" : c < ' ' ?
    "\\u" * string(UInt16(c); base=16, pad=4) : string(c) for c in x) * "\""
to_json(x::AbstractVector) = "[" * join(map(to_json, x), ",") * "]"
to_json(x::AbstractDict) = "{" * join((to_json(string(k)) * ":" * to_json(v) for (k, v) in x), ",") * "}"
