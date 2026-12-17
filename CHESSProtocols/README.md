# CHESSProtocols.jl

`CHESSProtocols` holds protocols: documents written at the level of a technician's steps, such as
"dilute stock A into plate 3". A protocol is a JSON file and the source of truth. Step types, each with
a version, define how a step is checked and how it compiles to instructions, the operations CHESS plans
and records. Compiling goes through five passes (parse, bind, expand, verify, lower) to a lowering
target, and every instruction keeps a trace to the step it came from.

The package provides the protocol file format with a content hash, the step-type interface and its
registry, the lowering-target interface with a memory target, a file target and a database target,
validation of a protocol against the registered step types, and `compile`, which runs the passes, keeps
the intermediate form of every step, stamps the step-type versions used and collects every error with
its step and composite path. The database target reconstructs state at a ledger position, including the
planned state of earlier protocols, and uploads the instructions in one transaction. The compiler core
depends on `CHESSCore` only; the database target is a package extension that loads with `CHESSDatabase`.

## Installation

CHESSProtocols is a package of the [CHESS](https://github.com/jensenlab/CHESS) repository and is
installed with it. Follow the [CHESS installation instructions](https://jensenlab.github.io/CHESS/dev/#Installation),
then, in the clone, start Julia with the CHESSProtocols environment:

```bash
julia --project=CHESSProtocols
```

## Documentation

See [Protocols](https://jensenlab.github.io/CHESS/chessprotocols/dev/manual/protocols/) in the manual.
