# Database Architecture

```@meta
DocTestSetup = :(using CHESS)
```

`CHESSDatabase` persists everything built with `CHESSCore` to a SQLite database. `create_db(path)`
builds a new schema at `path`, and `connect_SQLite(path)` opens the connection that every other
function in the package uses:

```jldoctest db_architecture
julia> path = joinpath(mktempdir(), "lab.db");

julia> create_db(path);

julia> connect_SQLite(path)
```

`create_db` also enables foreign-key enforcement, so the database rejects any write that would
leave a reference pointing at a row that does not exist. The relationships described below are
enforced by the database.

Each table below is listed as `Name(column, column, ...)`.

## Core identity

- `Ledger(ID, SequenceID, Time)` numbers every event in order, and the history in every other
  table refers to it. See [The Ledger](ledger.md).
- `LocationTypes(Name)` and `Locations(ID, Name, Type)` hold one row for every committed
  `Location`, whatever its Julia type.
- `Barcodes(Barcode, LocationID, Name)` maps a physical barcode string to the `Location` it is attached to now,
  and `LocationID` is null while it is detached.
- `BarcodeEvents(ID, LedgerID, Barcode, LocationID, Kind, Time)` has a row for every attach or detach of a
  barcode (`Kind` is `attach` or `detach`). Databases made before the table existed gain it, with an attach
  event for each barcode already attached (no ledger entry or time), when they are connected to.
- `Containment(WellID, ContainerID, RowIdx, ColIdx)` records which labware each well belongs to, and the
  well's position in it. A well never leaves its labware, so a row is written once when the well is
  created and is never repaired or changed by amending the ledger. It is not a cache. Databases made
  before the table existed gain it, filled from the parent caches, when they are connected to
  ([`rebuild_containment!`](@ref) repeats that fill). [`well_container`](@ref),
  [`well_containers`](@ref) and [`container_wells`](@ref) read it.

## Lots

- `Products(ID, Supplier, CatalogNumber, ProductName, ManufacturerNumber, Grade, Notes,
  ReagentComponentID)` holds each supplier product that a lot refers to, once. `ReagentComponentID` is
  the reagent that the product is registered under, or `NULL`.
- `ObservedLots(ID, LedgerID, LocationID, ProductID, Lot, GTIN, Quantity, Unit, Cost, Received, Expires, Notes, ...)`
  holds the lot that a labware was received as. See [Observations](observations.md).

## Components and chemistry

`Components(ID, Type, Origin)`, `Reagents(ComponentID, Name, Type, MolecularWeight, Density, CID)`,
`Species(ID, Name, Charge, Formula, MolecularWeight, CID, Origin)`, `Dissolutions(ID, ReagentComponentID,
SpeciesID, Coefficient)`, and `Strains(ID, ComponentID, Name)` persist the
`Reagent`, `Species`, `Strain`, and `Dissolution` types of `CHESSCore`. A species with an
elemental formula stores the formula as a Hill-order string and no molecular weight, since the weight
derives from the formula. A species without a formula stores its molecular weight. A species' PubChem ID
is stored in `Species.CID`. The `Reagents.CID` column belongs to databases written before PubChem IDs moved to
species. It is no longer read, and [`migrate_chemistry!`](@ref) copies it onto the species of a reagent made of
one species.

A reagent is identified by its name and type, and a species by its name and charge. A correction to a reagent's
molecular weight, density or dissolution, or to a species' formula, molecular weight or PubChem ID, keeps the ID.
The `Reagents`, `Dissolutions` and `Species` tables hold the current definition. `Origin` is the library that
defines the component, as the loader recorded it, and is `NULL` for a component made in code outside a library.

### Definition snapshots

`Definitions(ID, Kind, SubjectID, Hash, Definition, Origin, RecordedAt)` holds a dated snapshot of a definition
each time it changes. `Kind` is `"Reagent"` or `"Strain"` (`SubjectID` is a `Components.ID`) or `"Species"` (a `Species.ID`).
`Definition` is canonical JSON with sorted keys, `Hash` is its SHA-256, and a definition that equals the latest
snapshot is not stored again. A reagent's snapshot includes the species in its dissolution, so it holds
everything the reagent refers to. A strain's snapshot holds its registered entry with its taxon, its constructs and
the species of its marker agents; [`get_strain_definition`](@ref) reads it as plain data. [`record_definition!`](@ref) stores a snapshot and
[`definition_history`](@ref) lists them.

`get_component` and [`get_species`](@ref CHESSDatabase.get_species) read the snapshot recorded at or before a `time` (the first one,
when `time` is earlier than all of them). The reconstruction functions pass their own `time`, so an experiment is
reconstructed with the definitions current at its time and the result does not depend on the library files.
A database that has no snapshots reads the current tables.

### Library log

`LibraryLog(ID, Library, Version, Hash, Time)` records the libraries that wrote to the database: one row for
each library name, version and content hash, added by the first write made with it. The hash is the SHA-256 of the
files in the library's data directory ([`CHESSCore.loaded_libraries`](@ref)). Writing with a version older than
the newest one logged for the same library gives a warning. [`library_log`](@ref) returns the table.
`Definitions` and `LibraryLog` are append-only: the database refuses updates and deletions.

A database written before these tables existed is not migrated. Connecting to it warns, and uploading a
component to it fails.

A strain is stored as its internal name only, with a `Components` row of type `Strain`, in the same way
that a reagent has a `Components` row. The taxon, parent, genotype, markers, aliases and properties of a
strain stay in its `StrainEntry` in the library and are not copied into the database. A strain read back
from the database is a `Strain` with that name, which resolves against the registered entry when one is
loaded and is still a valid component when none is. Databases written before the `Strains` table existed
hold an `Organisms` table. It is not migrated and is no longer read. A new database creates `Strains`
empty, and replaying the ledger through reconstruction fills it.

A database created before the `Chemicals` and `CompositionRules` tables were renamed `Species` and
`Dissolutions` is converted by
[`migrate_chemistry!`](@ref).

## Environment

`Attributes(Attribute, BaseUnit)` is the registry of attribute kinds, and [`get_all_attributes`](@ref)
returns it as a `DataFrame`. `EnvironmentAttributes(ID,
LedgerID, LocationID, Attribute, Value, Unit, Time, InstrumentID, InstrumentTime)` has one row for
every `set_attribute!` call.

## Operations

Every mutating `CHESSCore` operation has a matching append-only table: `Transfers`, `Discards`, `Movements`,
`Reads`, `Locks`, `Activity`, `InstrumentSettings`, and `Names` (renames). Observations are kept in
`ObservedComponents`, `ObservedAttributes`, `ObservedParents`, `ObservedLocks`, `ObservedActivity`,
`ObservedSterility`, and `ObservedLots`. `Voids` records withdrawn entries (see [The Ledger](ledger.md)).
Each of these rows has a `LedgerID`, which places it in the history. `Transfers`, `Discards`, `Movements`,
`Reads`, `InstrumentSettings`, and `Voids` also have an `InstrumentID` and `InstrumentTime`, which record the
instrument that performed the operation, if any. `Locks`, `Activity`, and `Names` do not. The `InstrumentID`
columns are indexed. See [Instrument Interfaces](instrument-interfaces.md).

A [`DNA`](@extref CHESSCore :jl:type:`CHESSCore.DNA`) is stored when it is first used: a row in `Components`,
a row in `Reagents` with the type `DNA`, and a snapshot of its definition. [`get_dna`](@ref) reads it back by
name, and [`upload_component`](@ref CHESSDatabase.upload_component) corrects it.

## Caching

A family of `Cached*` tables stores snapshots of derived state, so that reconstructing a location
does not always replay its entire history. The tables are `CachedAncestors`, `CachedDescendants`,
`CachedEnvironments`, `CachedContents`, and `CachedLockActivity`. The backing tables
`CachedChildSets`, `CachedAttributeSets`, and `CachedStocks` store each shared child set, attribute
set, and stock once. See [Caching & Repair](caching-repair.md).

## Indexes

The ledger and the operation tables are indexed by the location an operation concerns and by its ledger
entry, so that rebuilding one location does not have to read every row of the ledger. The indexes are
named `idx_chess_<table>_<columns>`. [`create_db`](@ref) creates them. [`connect_SQLite`](@ref) adds
them to an existing database that lacks them, whatever its size, and warns that it did; building them is a
one-time cost. [`create_indexes!`](@ref) builds them on request.
An index is not created when the database already has one with the same leading columns, whoever made
it. [`drop_indexes!`](@ref) removes the `idx_chess_*` indexes and no others.

The ledger records a time with each entry, and the time of a new entry is never earlier than the time
of the entry before it, even if the computer's clock has been set back. Allocating the sequence ID of a
new entry is a single statement, so two programs writing to the same database never receive the same
sequence ID.

## Experiments, runs, protocols, and encumbrances

The tables `Experiments`, `Runs`, `Protocols`, `ProtocolEnforcement`, `Encumbrances`, and
`EncumbranceCompletion`, and a matching `Encumbered*` family of operation tables, group and reserve
future work for an experiment. See [Encumbrances](encumbrances.md) for protocols and encumbrances.

## Running SQL

[`query_db`](@ref) runs a statement that returns rows and gives a `DataFrame`. [`execute_db`](@ref)
runs a statement that changes the database, such as `INSERT`, `UPDATE`, or `CREATE`. Both take a
vector of parameters for the `?` placeholders of the statement. Parameters are safer than building
the SQL with string interpolation. Both raise an error if no database is connected.

[`sql_transaction`](@ref) runs a function in a transaction. If the function throws, every write that
it made is rolled back, and otherwise it returns the value of the function. `upload` and `update` use
it, so an operation and its database record succeed or fail together. [`sql_commit`](@ref) and
[`sql_rollback`](@ref) commit and roll back a named savepoint, and most code uses
`sql_transaction` instead:

```jldoctest db_architecture
julia> execute_db("CREATE TABLE Scratch (Name TEXT)");

julia> execute_db("INSERT INTO Scratch (Name) VALUES (?)", ["first"]);

julia> try
           sql_transaction() do
               execute_db("INSERT INTO Scratch (Name) VALUES (?)", ["second"])
               error("fail after the insert")
           end
       catch
       end

julia> query_db("SELECT Name FROM Scratch")
1×1 DataFrame
 Row │ Name
     │ String
─────┼────────
   1 │ first
```
