# CHESSCore

`CHESSCore` is the in-memory lab engine. It defines the `Location`, `Stock`, `Attribute`, and `Read` types and the
operations that act on them, such as `move_into!`, `transfer!`, `set_attribute!`, and `record_read!`. It has no
database dependency.

CHESSCore is a package of the CHESS repository and is installed with it, as the [CHESS installation instructions](@extref CHESS `Installation`) describe.

- [Locations](manual/core-concepts.md) is the first page of the manual.
- [API Reference](api/core.md) lists every documented function, macro, and type.
