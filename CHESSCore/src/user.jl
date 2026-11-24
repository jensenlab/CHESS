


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

"""
function register_lab(lab_module::Module)
    push!(CHESSCore.labmodules,lab_module)
    if lab_module !== CHESSCore
        merge!(CHESSCore.chemprops,_chemprops(lab_module))
        merge!(CHESSCore.dissolutions,_dissolutions(lab_module))
        for (reagent,products) in _reagent_products(lab_module), product in products
            add_reagent_product!(reagent,product)
        end
        merge!(CHESSCore.orgprops,_orgprops(lab_module))
        merge!(CHESSCore.location_kinds,_locationkinds(lab_module))
        merge!(CHESSCore.attribute_kinds,_attributekinds(lab_module))
        merge!(CHESSCore.read_kinds,_readkinds(lab_module))
        merge!(CHESSCore.stock_recipes,_stockrecipes(lab_module))
        foreach(load_library,_library_dirs(lab_module))
    end


end