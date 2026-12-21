# Products & Registries

The data-file registry that holds the lab's products, materials, interfaces and chemistry, and the
geometry that decides what fits where. See [Locations](../manual/core-concepts.md) for how products
become locations, and [Registering Lab Constants](../manual/registering-lab-constants.md) for how a library
directory is structured and loaded.

## Registries and sources

```@autodocs
Modules = [CHESS.CHESSCore]
Pages = ["registry/registry.jl", "registry/reader.jl", "registry/loader.jl", "registry/errors.jl",
         "registry/hash.jl", "registry/source.jl", "registry/families.jl", "registry/collisions.jl"]
```

## Materials and interfaces

```@autodocs
Modules = [CHESS.CHESSCore]
Pages = ["registry/materials.jl", "registry/interfaces.jl"]
```

## Products

```@autodocs
Modules = [CHESS.CHESSCore]
Pages = ["products/labware.jl", "products/heads.jl", "products/instruments.jl",
         "products/facets.jl", "products/families.jl", "products/compatibility.jl"]
```

## Geometry and fit

```@autodocs
Modules = [CHESS.CHESSCore]
Pages = ["geometry/shapes.jl", "geometry/slots.jl", "geometry/fit.jl"]
```
