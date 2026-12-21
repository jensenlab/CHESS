"""
    collision_report(; library=nothing)

The names that several loaded libraries define, and entries of different names that look like the same thing.
It informs a maintainer, who may promote an entry, remove a copy or rename one; it never fails
[`check_library`](@ref). With `library`, only the rows that involve that library.

Returns a vector of named tuples with `kind` and `registry`:

- `kind = :same_name`: `name`, `libraries`, and `identical`, whether the libraries define it alike.
- `kind = :look_alike`: `entries`, the `library/name` of each entry, and `reason`: they share a PubChem ID, or
  a supplier and catalog number.

Entries that define one name identically are not listed as look-alikes of one another.
"""
function collision_report(;library::Union{Nothing,AbstractString}=nothing)
    rows = NamedTuple[]
    for (rname,reg) in sort!(collect(registries);by = first), (n,definitions) in sort!(collect(reg.definitions);by = first)
        length(definitions) > 1 || continue
        libraries = sort!(collect(keys(definitions)))
        identical = length(unique(_definition(definitions[l]) for l in libraries)) == 1
        push!(rows,(kind = :same_name,registry = rname,name = n,libraries = libraries,identical = identical))
    end
    append!(rows,_look_alikes(ReagentEntry,e -> e.composition.pubchemid,"a PubChem ID"))
    append!(rows,_look_alikes(SpeciesEntry,e -> e.pubchemid,"a PubChem ID"))
    append!(rows,_catalog_look_alikes())
    library === nothing && return rows
    filter(r -> r.kind === :same_name ? library in r.libraries : any(startswith(e,library*"/") for e in r.entries),rows)
end

# One definition per distinct entry: the first library of each group of libraries that agree.
function _distinct_definitions(reg)
    out = Tuple{String,String,Any}[] # (library, name, entry)
    for (n,definitions) in reg.definitions
        seen = Set{String}()
        for l in sort!(collect(keys(definitions)))
            d = _definition(definitions[l])
            d in seen && continue
            push!(seen,d)
            push!(out,(l,n,definitions[l]))
        end
    end
    out
end

function _look_alikes(::Type{E},key::Function,what::AbstractString) where {E<:RegistryEntry}
    reg = registry(E)
    groups = Dict{Any,Vector{String}}()
    for (l,n,e) in _distinct_definitions(reg)
        k = key(e)
        ismissing(k) && continue
        push!(get!(() -> String[],groups,k),string(l,"/",n))
    end
    [(kind = :look_alike,registry = reg.name,entries = sort!(es),reason = "$what ($k)")
        for (k,es) in sort!(collect(groups);by = first) if length(es) > 1]
end

# Reagents whose products share a supplier and catalog number.
function _catalog_look_alikes()
    groups = Dict{Tuple{String,String},Set{String}}()
    add(l,n,products) = for p in products
        ismissing(p.catalog_number) && continue
        push!(get!(() -> Set{String}(),groups,(p.supplier,p.catalog_number)),string(l,"/",n))
    end
    for (l,n,e) in _distinct_definitions(registry(ReagentEntry))
        add(l,n,e.products)
    end
    for (l,n,e) in _distinct_definitions(registry(ReagentProductsEntry))
        add(l,n,e.products)
    end
    rows = NamedTuple[]
    for ((supplier,catalog),entries) in sort!(collect(groups);by = first)
        # the same reagent name from several libraries is one reagent
        names = unique(last(split(e,"/";limit=2)) for e in entries)
        length(names) > 1 || continue
        push!(rows,(kind = :look_alike,registry = :reagents,entries = sort!(collect(entries)),
            reason = "supplier $supplier and catalog number $catalog"))
    end
    rows
end
