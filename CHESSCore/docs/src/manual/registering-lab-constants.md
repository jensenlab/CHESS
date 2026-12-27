# Registering Lab Constants

```@meta
DocTestSetup = :(using CHESSCore, Unitful)
DocTestFilters = [r"and by [^.]*?\.? Registered" => s"and by Main. Registered"]
```

[`add_species!`](@ref), [`add_reagent!`](@ref), [`add_product!`](@ref), [`add_attribute_kind!`](@ref),
[`add_read_kind!`](@ref) and [`add_stock!`](@ref) define species, reagents, products, attribute kinds, read kinds and
stocks in Julia code, for scripts and tests. Each constant is recalled with a string macro:

| Constant | Defined with | Recalled with |
|---|---|---|
| Species | [`add_species!`](@ref) | `spc"..."` |
| Reagent | [`add_reagent!`](@ref) | `rgt"..."` |
| Stock | [`add_stock!`](@ref) | `stock"..."` |
| Organism | data files only | `org"..."` |
| Labware, instruments and heads | [`add_product!`](@ref) or product files (see [Products](core-concepts.md#Products)) | `loc"..."` |
| Attribute, read | [`add_attribute_kind!`](@ref), [`add_read_kind!`](@ref) | `attr"..."`, `read"..."` |

Definitions made in code exist only in the session that runs them, and CHESSCore needs nothing else to define and use
a reagent, species or stock (see [Reagents & Species](reagents-species.md)). A library is a Julia package that holds
the definitions of a lab as data files, so that each lab member and script loads the same entries. A library is
loaded as a lab module, which `register_lab` records.

## Constants defined in code

[`add_species!`](@ref), [`add_reagent!`](@ref), [`add_product!`](@ref), [`add_attribute_kind!`](@ref),
[`add_read_kind!`](@ref) and [`add_stock!`](@ref) are functions: they register an entry in the species, reagent,
attribute kind, read kind or stock registry and return the value, which a script assigns to a name of its own. The pattern follows [Unitful.jl](https://github.com/PainterQubits/Unitful.jl), which registers units
and dimensions with `@unit` and `@dimension` and recalls them with `u"..."`. The examples below use a small lab
module:

```jldoctest registering
julia> module MyLab
       using CHESSCore, Unitful
       const Turbidity = add_attribute_kind!(:Turbidity, u"percent")
       const ethanol = add_reagent!("ethanol"; phase = :liquid, molar_mass = 46.07u"g/mol", density = 0.789u"g/mL", pubchemid = 702)
       end;

julia> CHESSCore.register_lab(MyLab);
```

### What `register_lab` records

Species and reagents need no storage in the lab module: their entries come back from the library's data files
whenever the library loads. Attribute and read kinds and stocks are bound by the module to a `const`. Labware, instruments, and heads are product entries described in [Products](core-concepts.md#Products).

[`CHESSCore.register_lab(lab_module)`](@ref) adds `lab_module` to `CHESSCore.labmodules` and, unless `lab_module` is
`CHESSCore`, records the module's constants in the central tables. It loads the module's data files, then records the
chemical properties, dissolution and products of every reagent of the library, and collects the attribute and read kinds
and the stocks that the module binds. Reagents have no central registry (see [`registry_summary`](@ref)
below). It is typically called once from the module's `__init__`.

### Duplicate registration

A name may be defined more than once only with the same definition. A differing definition is an error that
names both origins, whether the two come from data files, from [`add_species!`](@ref) and [`add_reagent!`](@ref), or
from [`add_attribute_kind!`](@ref), [`add_read_kind!`](@ref) and [`add_stock!`](@ref). No library takes priority over another. `MyLab` already registered `Turbidity`, so a different
unit fails:

```jldoctest registering
julia> add_attribute_kind!(:Turbidity, u"OD")
ERROR: Duplicate Entry Error: attribute_kinds entry "Turbidity" is defined differently by MyLab and by the session. Registered entries are never edited in place; give the changed entry a new name.
```

Within one session, [`add_species!`](@ref) and [`add_reagent!`](@ref) throw a `DuplicateEntryError` when a name is
registered again with another definition, and do nothing when the definition is the same. A conflict between two lab
modules is still found by `register_lab`.

### Namespaces

A lab module can register hundreds of constants, and loading it should not add all of them to the
namespace of the loading code. None of the registration functions exports the names it defines. The constant
exists in the module, and `names` lists it only when called with `all=true`. Each macro has a
paired string macro that looks a name up safely: `@attr_str`, `@read_str`, `@spc_str`,
`@rgt_str`, `@org_str`, and `@stock_str`.

### How the string macros resolve a name

`spc"..."` and `rgt"..."` look a name up in the species and reagent registries first, among the entries of the
libraries whose lab modules the caller has loaded, of CHESSCore, and of the session. A name that those libraries
define differently throws an `AmbiguousEntryError` that lists the `library/name` forms, and `spc"library/name"` picks one.
The functions [`species`](@ref) and [`reagent`](@ref) do the same lookup when the code runs, which finds an entry
registered earlier in the same block. All string macros then use the same lookup of constants:

1. Search the lab modules visible to the caller. When the code runs, this list is built from
   `CHESSCore.labmodules`, keeping only modules that the calling module has itself loaded.
   Registering a lab module globally is not enough on its own.
2. If nothing matches, try charge-symbol candidates, in which ASCII `+` and `-` are converted to
   Unicode superscripts (see [Reagents & Species](reagents-species.md)).
3. If the name exists in a globally registered lab module that is not visible to the caller, an
   error names the module that must be loaded:

   ```jldoctest registering
   julia> module OtherModule
          using CHESSCore
          turbidity() = attr"Turbidity"
          end
   ERROR: LoadError: ArgumentError: Symbol `Turbidity` was found in the globally registered lab module MyLab
   but was not in the provided list of lab modules CHESSCore.

   (Consider `using MyLab` in your module?)
   ```
4. If the name does not exist anywhere, a typo-tolerant "did you mean" search runs against the
   visible modules.

If a name resolves in more than one visible module, the last registered one wins, and a warning is
logged if the values differ.

### Browsing registered constants

[`registry_summary`](@ref) collects every registered constant into one `NamedTuple`, keyed by
category. It is the fastest way to see what a lab module defines:

```jldoctest registering
julia> registry_summary([CHESSCore, MyLab]).reagents
1-element Vector{NamedTuple}:
 (module_ = MyLab, name = :ethanol, type = Liquid, molecular_weight = 46.07 g mol⁻¹, density = 0.789 g mL⁻¹, pubchemid = 702, products = ReagentProduct[])
```

With no arguments, `registry_summary()` covers every lab module registered globally. Unlike the
string macros, it is not limited to modules visible to the caller. The `organisms`, `locations`,
`attributes`, and `reads` entries come from the central registries. An `organisms` row holds the name,
display name, taxon, scientific name, parent and aliases of a registered strain. The `reagents`, `species`,
and `stocks` entries are found by scanning each module's names and filtering by type, because
reagents and species have no central registry. The `stocks` entries therefore include recipes from data
files, stocks from `add_stock!`, and any other `Stock` constant of a module.
