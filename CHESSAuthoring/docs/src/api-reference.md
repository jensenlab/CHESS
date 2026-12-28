```@meta
CurrentModule = CHESSAuthoring
```

# API Reference

```@docs
CHESSAuthoring
```

## Adding entries

```@docs
search
preview
publish
AuthoringError
```

## Auditing and reporting

```@docs
check
collisions
build_catalog
```

## New libraries

```@docs
create_library
```

## Internals

These are not exported. They are the steps behind [`preview`](@ref), listed so that the files of an addition
can be inspected without loading a library.

```@docs
CHESSAuthoring.FileChange
CHESSAuthoring.file_changes
CHESSAuthoring.render
CHESSAuthoring.data_toml
```
