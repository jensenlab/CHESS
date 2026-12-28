# CHESSLibrary

`CHESSLibrary` is a starter set of lab constants: species, reagents, organism taxa, labware, instruments, and
standard stock recipes. They are data files in its `library/` directory, one TOML file per entry. Attributes and
reads are defined with `add_attribute_kind!` and `add_read_kind!` in its source. It can serve as a template for
the library of another lab.

CHESSLibrary is registered in the Jensen Lab registry. Add the registry as the [CHESS installation instructions](@extref CHESS `Installation`) describe, then run `Pkg.add("CHESSLibrary")`.

- [Library Catalog](api/catalog.md) lists every registered entry.
- [API Reference](api/library.md) lists the functions of the package.
- [CHESSAuthoring](@extref CHESSAuthoring :doc:`index`) drafts additions and corrections to a library from structured fields and checks them.
- [Library Data Files](manual/library-data.md) describes the data files.
- [Registering Lab Constants](@extref CHESSCore :doc:`manual/registering-lab-constants`) describes how to define constants in code.

## Works with

- **PourfectoLibrary** holds the liquid-handler instruments, heads and configurations in the same data file format.
  Its entries appear in the [Library Catalog](api/catalog.md). See [Pourfecto](@extref Pourfecto :doc:`index`).
