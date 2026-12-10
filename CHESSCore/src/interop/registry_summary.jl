
"""
    registry_summary(context=vcat([CHESSCore],CHESSCore.labmodules))

Assemble every registered constant across `context` (a `Module` or list of `Module`s, default:
`CHESSCore` plus every module registered via [`register_lab`](@ref)) into one `NamedTuple`, keyed by
category: `reagents`, `species`, `organisms`, `locations`, `attributes`, `reads`, `stocks`.

`organisms`/`locations`/`attributes`/`reads` are read directly from CHESSCore's central registries
(the strain registry, the labware and instrument product registries, [`attribute_kinds`](@ref) and [`read_kinds`](@ref)), which
already hold everything needed. `reagents`/`species` have no such registry, and `stocks`'
registry ([`stock_recipes`](@ref)) only reflects `Stock`s explicitly registered via
[`@stock`](@ref) -- so like [`symbol`](@ref)'s own reverse lookup, all three are instead found here
by scanning `names(m; all=true)` of each module in `context` and filtering by type. This
deliberately finds every `Stock` in scope for a complete summary, including ones never registered
via `@stock` -- unlike [`@stock_str`](@ref)'s intentionally registry-only lookup.

This is a pure data-assembly step, intended as the groundwork for documentation generation (e.g. a
script that renders the result to Markdown/HTML) -- it does not itself produce any rendered output.
"""
function registry_summary(context=vcat([CHESSCore],CHESSCore.labmodules))
    mods = context isa Module ? [context] : context

    reagents = NamedTuple[]
    species = NamedTuple[]
    stocks = NamedTuple[]
    for m in mods
        for n in names(m; all=true)
            _is_generated_name(n) && continue
            isdefined(m,n) || continue
            v = getfield(m,n)
            if v isa Reagent
                push!(reagents,(module_=m,name=n,type=typeof(v),molecular_weight=molecular_weight(v),density=density(v),pubchemid=pubchemid(v),products=reagent_products(v)))
            elseif v isa Species
                push!(species,(module_=m,name=n,charge=charge(v),molecular_weight=molecular_weight(v),pubchemid=pubchemid(v)))
            elseif v isa Stock
                push!(stocks,(module_=m,name=n,type=typeof(v)))
            end
        end
    end

    organisms = [(name=e.name,display_name=e.display_name,taxon=e.taxon,scientific_name=taxon(e).scientific_name,
                  parent=e.parent,aliases=e.aliases) for e in entries(StrainEntry)]
    locations = vcat([(name=v.name,kind=:labware,vendor=v.vendor,catalog_number=v.catalog_number,capacity=wellcapacity(v),is_instrument=false) for v in values(registry(LabwareProduct).entries)],
                     [(name=v.name,kind=:instrument,vendor=v.vendor,catalog_number=v.catalog_number,capacity=missing,is_instrument=is_capable(v)) for v in values(registry(InstrumentProduct).entries)])
    attributes = [(name=k,unit=v.unit) for (k,v) in CHESSCore.attribute_kinds]
    reads = [(name=k,unit=v.unit,allowed_values=v.allowed_values) for (k,v) in CHESSCore.read_kinds]

    return (reagents=reagents,species=species,organisms=organisms,locations=locations,attributes=attributes,reads=reads,stocks=stocks)
end
