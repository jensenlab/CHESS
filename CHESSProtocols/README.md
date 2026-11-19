# CHESSProtocols.jl

`CHESSProtocols` holds protocols: documents written at the level of a technician's steps, such as
"dilute stock A into plate 3". A protocol is a JSON file and the source of truth. Step types, each with
a version, define how a step is checked and how it compiles to instructions, the operations CHESS plans
and records. Compiling goes through five passes (parse, bind, expand, verify, lower) to a lowering
target, and every instruction keeps a trace to the step it came from.

The package provides the protocol file format with a content hash, the step-type interface and its
registry, the lowering-target interface with a memory target and a file target, validation of a
protocol against the registered step types, and a dry run that collects every error with its step and
composite path. The compiler core depends on `CHESSCore` only.

## Installation

CHESSProtocols is a package of the [CHESS](https://github.com/jensenlab/CHESS) repository and is
installed with it. Follow the [CHESS installation instructions](https://jensenlab.github.io/CHESS/dev/#Installation),
then, in the clone, start Julia with the CHESSProtocols environment:

```bash
julia --project=CHESSProtocols
```

## Documentation

See [Protocols](https://jensenlab.github.io/CHESS/dev/manual/protocols/) in the manual.
