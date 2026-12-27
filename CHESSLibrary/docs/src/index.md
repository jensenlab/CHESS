# CHESSLibrary

`CHESSLibrary` is a starter set of lab constants: species, reagents, organism taxa, labware, instruments, and
standard stock recipes. They are data files in its `library/` directory, one TOML file per entry. Attributes and
reads are defined with `add_attribute_kind!` and `add_read_kind!` in its source. It can serve as a template for the library of
another lab.

CHESSLibrary is a package of the CHESS repository and is installed with it, as the [CHESS installation instructions](@extref CHESS `Installation`) describe.

- [Library Catalog](api/catalog.md) lists every registered entry.
- [API Reference](api/library.md) lists the functions of the package.
- [CHESSAuthoring](@extref CHESSAuthoring :doc:`index`) drafts additions and corrections to a library from structured fields and checks them.
- [Registering Lab Constants](@extref CHESSCore :doc:`manual/registering-lab-constants`) describes how to define them.
