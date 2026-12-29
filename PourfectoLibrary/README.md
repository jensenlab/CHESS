# PourfectoLibrary

Library data for the liquid handlers that Pourfecto schedules. It holds:

- the liquid-handler heads (`library/heads/`) and instruments (`library/instruments/`): Cobra, Nimbus, Mantis, Tempest, PlateMaster and the pipettes,
- the manufacturer-fixed deck layouts (`library/pourfecto_decks/`),
- the labware entries of every instrument model (`library/labware_entries/`), one per labware that the model may use, with the sources of its settings,
- a default set of instrument configurations, run settings and plate names. Every name ends in `_default` (`nimbus_default`, `cobra_default`), and the plate names are placeholders.

Generic instruments such as incubators, balances and plate readers are in `CHESSLibrary`.

A lab that arranges its own decks defines its configurations in its own library package under its own names and plate names. The file formats are described in [Library Data Files](../CHESSLibrary/docs/src/manual/library-data.md).

`using Pourfecto` loads this package together with `PourfectoCore`.
