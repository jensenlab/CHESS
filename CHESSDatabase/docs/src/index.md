# CHESSDatabase

`CHESSDatabase` records every operation on `CHESSCore` objects in an append-only SQLite ledger and rebuilds the state
of any location, at any point in history, by replaying it.

CHESSDatabase is a package of the CHESS repository and is installed with it, as the [CHESS installation instructions](@extref CHESS `Installation`) describe.

- [Database Architecture](manual/db-architecture.md) is the first page of the manual.
- [API Reference](api/database.md) lists every documented function and type.
- The [Tutorial](@extref CHESS :doc:`tutorial`) shows the whole cycle of recording and reconstruction.
