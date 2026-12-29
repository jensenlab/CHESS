# CHESSCore

`CHESSCore` is the in-memory lab engine. It defines the `Location`, `Stock`, `Attribute`, and `Read` types and the
operations that act on them, such as `move_into!`, `transfer!`, `set_attribute!`, and `record_read!`. It has no
database dependency.

CHESSCore is registered in the Jensen Lab registry. Add the registry as the [CHESS installation instructions](@extref CHESS `Installation`) describe, then run `Pkg.add("CHESSCore")`.

- [Locations](manual/core-concepts.md) is the first page of the manual.
- [API Reference](api/core.md) lists every documented function, macro, and type.

## Works with

- **CHESSLibrary** is the public library of lab constants. Its species, reagents, stock recipes, taxa, labware and
  instruments are data files that load as a lab module, and the string macros recall them like constants defined in
  code. See [Library Data Files](@extref CHESSLibrary :doc:`manual/library-data`) for the file formats and
  [Library Catalog](@extref CHESSLibrary :doc:`api/catalog`) for the entries.
- **CHESSAuthoring** drafts, corrects and checks the data files of a library. See
  [CHESSAuthoring](@extref CHESSAuthoring :doc:`index`).
- **CHESSDatabase** records the operations on locations in a ledger and commits the locations that `build_location`
  makes. See [The Ledger](@extref CHESSDatabase :doc:`manual/ledger`),
  [Committing & Uploading](@extref CHESSDatabase :doc:`manual/committing-uploading`) and
  [Database architecture](@extref CHESSDatabase :doc:`manual/db-architecture`), which describes the `Strains` table.
- **CHESSExperiments** matches the organism columns of an experimental design to strains by name or alias. See
  [Experiments](@extref CHESSExperiments :doc:`manual/experiments`).
- **CHESSProtocols** turns stock recipes into protocols and checks the step types of a recipe's template. See
  [Protocols from recipes](@extref CHESSProtocols :doc:`manual/protocols`).
