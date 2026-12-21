


"""
    register_lab(lab_module::Module)

Makes CHESSCore aware of lab objects defined in a new lab module and allows the string macros [`@spc_str`](@ref) and [`@org_str`](@ref) to work with the objects.
When defining new lab objects, make sure to call `register_lab`. Data-file libraries the module declares with
[`@library_data`](@ref) are loaded into the registries (see [`load_library`](@ref)).

Example:

```julia
# in a custom module
module MyLab
using CHESSCore

function __init__()
    ...
    CHESSCore.register_lab(MyLab)
    ...
end
end #module
```

Two libraries may define the same name only with the same definition; otherwise this throws
`DuplicateEntryError` naming both.

"""
function register_lab(lab_module::Module)
    push!(CHESSCore.labmodules,lab_module)
    if lab_module !== CHESSCore
        _merge_table!(:chemical_properties,CHESSCore.chemprops,_chemprops,lab_module)
        _merge_table!(:dissolutions,CHESSCore.dissolutions,_dissolutions,lab_module)
        for (reagent,products) in _reagent_products(lab_module), product in products
            add_reagent_product!(reagent,product)
        end
        _merge_table!(:attribute_kinds,CHESSCore.attribute_kinds,m -> _kind_constants(m,AttributeKind),lab_module)
        _merge_table!(:read_kinds,CHESSCore.read_kinds,m -> _kind_constants(m,ReadKind),lab_module)
        _merge_table!(:stock_recipes,CHESSCore.stock_recipes,_stockrecipes,lab_module)
        for dir in _library_dirs(lab_module)
            load_library(dir;library=string(nameof(lab_module)))
        end
        check_organism_registries()
        foreach(f -> f(lab_module),lab_registered_hooks)
    end
end
# The kinds of type `T` that module `m` binds as constants, keyed by name. Kinds are found this way, not
# through a table, so that they survive the precompilation of a lab module.
function _kind_constants(m::Module,::Type{T}) where T
    kinds = Dict{Symbol,T}()
    for n in names(m;all=true)
        _is_generated_name(n) && continue
        isdefined(m,n) && isconst(m,n) || continue
        v = getfield(m,n)
        v isa T && (kinds[v.name] = v)
    end
    kinds
end

# Whether two definitions of one name in a lab table agree.
_same_definition(a,b) = isequal(a,b)

# The libraries other than `lab_module` whose own table `table_of(m)` holds `key`.
function _definers(table_of,key,lab_module::Module)
    names = [string(nameof(m)) for m in labmodules if m !== lab_module && haskey(table_of(m),key)]
    isempty(names) ? "CHESSCore or the session" : join(unique(names),", ")
end

# Add the lab module's own table to CHESSCore's, refusing to replace a different definition.
function _merge_table!(table::Symbol,target::AbstractDict,table_of,lab_module::Module)
    for (key,value) in table_of(lab_module)
        if haskey(target,key) && !_same_definition(target[key],value)
            throw(DuplicateEntryError(table,string(key),"","",_definers(table_of,key,lab_module),string(nameof(lab_module))))
        end
        target[key] = value
    end
    nothing
end

# Used by the registration macros: a name may be defined again only with the same definition.
function _check_redefinition(table::Symbol,target::AbstractDict,table_of,name::Symbol,value,m::Module)
    haskey(target,name) || return nothing
    _same_definition(target[name],value) || throw(DuplicateEntryError(table,string(name),"","",
        _definers(table_of,name,m),string(nameof(m))))
    nothing
end
