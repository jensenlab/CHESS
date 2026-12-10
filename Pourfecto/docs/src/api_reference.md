## API Reference

```@index
```

## Full docstrings

```@autodocs
Modules = [PourfectoCore, PourfectoCore.TestUtils, PourfectoLibrary]
Order = [:module, :type, :constant, :function, :macro]
Filter = x -> !(x isa Union{Type,Function}) || !(String(nameof(x)) in Main.MANUAL_DOCS)
```