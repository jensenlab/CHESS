## API Reference

```@index
```

## Full docstrings

```@autodocs
Modules = [Pourfecto, Pourfecto.TestUtils]
Order = [:type, :constant, :function, :macro]
Filter = x -> !(x isa Union{Type,Function}) || !(String(nameof(x)) in Main.MANUAL_DOCS)
```