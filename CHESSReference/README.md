# CHESSReference

The reference package holds complete liquid-handler configurations that one lab has published, so that a new lab can
plan a run at once:

- the deck layouts that the lab arranges, such as the Nimbus carriers and racks (`configurations/`, `pourfecto_decks/`),
- default run settings for every instrument configuration (`pourfecto_settings/`),
- placeholder plate names (`plate_names/`).

The heads, instruments, labware, labware allowances and the deck layouts fixed by the manufacturer, such as the Cobra's,
are in `CHESSLibrary`.

Load it together with Pourfecto:

```julia
using CHESS, CHESSReference, Pourfecto
configurations["nimbus"]
```

The plate names are placeholders: an instrument file names a plate type of the control software installed on the machine, so
replace them with the names of your installation. A lab with a different deck copies a layout into its own library, edits it
and stops loading this package. A lab that keeps these layouts writes its own run settings and plate names in its own library,
under names of its own, and refers to the layouts here.

Pourfecto's tests load this package explicitly, and a change to its data runs those tests.
