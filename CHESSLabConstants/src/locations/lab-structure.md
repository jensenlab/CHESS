# The physical structure of the lab

The agreed list of the lab's physical things, kept in version control. It has two readers. **You** fill it in and change it as the lab changes. **A session** reads it to write the Julia that registers the kinds (`@location_kind` and the occupancy rules) and, later, to seed a new database. Nothing reads it automatically yet.

Format version: 1. Cells marked `?` are for you to fill in. Rows marked **EXAMPLE** are placeholders: replace or delete them.

## Where the Julia goes

| What | File |
|---|---|
| General kinds and labware | `CHESS/CHESSLabConstants/src/locations/locations.jl` |
| Instrument kinds (with their capabilities) | `CHESS/CHESSLabConstants/src/locations/instruments.jl` |
| What may sit in what, and how much room it takes | `CHESS/CHESSLabConstants/src/locations/occupancy_rules.jl` (`set_occupancy_cost!`) |
| Kinds specific to the inventory (today only `Scale`) | `CHESSInventory/CHESSInventoryConstants/src/CHESSInventoryConstants.jl` (a pointer only; see below) |
| Scheduling models (head, deck, settings) | `CHESS/Pourfecto/src/instruments/` |

New kinds are registered in CHESSLabConstants. The CHESSInventory row stays as a pointer to where `Scale` is registered today.

A kind is source code and is shared by every tool. A **unit** (a named, physical thing such as "Nimbus 1") is data, not source.

## Part A. The physical units

One row per physical thing, parents before their children. `Parent` is the path of what it sits in, names joined by `/` (empty for the top). A name must be unique among the things in the same parent. A unit's `Kind` must be a kind from Part B (existing or proposed).

| Unit name | Kind | Parent | Notes |
|---|---|---|---|
| EXAMPLE Lab | Lab | | |
| Room 101 | Room | EXAMPLE Lab | main lab |
| Bench 1 | Bench | EXAMPLE Lab/Room 101 | |
| Chemical shelf A | Shelf | EXAMPLE Lab/Room 101 | |
| Freezer -20 A | Freezer | EXAMPLE Lab/Room 101 | |
| Freezer -20 A shelf 1 | Shelf | EXAMPLE Lab/Room 101/Freezer -20 A | |
| Fridge 4C A | Refrigerator | EXAMPLE Lab/Room 101 | |
| Nimbus 1 | Nimbus | EXAMPLE Lab/Room 101 | |
| Cobra 1 | Cobra | EXAMPLE Lab/Room 101 | |
| Plate reader 1 | Epoch2 | EXAMPLE Lab/Room 101 | |
| Balance 1 | Scale | EXAMPLE Lab/Room 101/Bench 1 | |
| ? | ? | ? | |

## Part B. Kinds

### B1. Instrument kinds that exist today

Read from the registry on 2026-11-13. A kind with no scheduling model (Part C) can still be a unit and still record what it did.

| Kind | Categories | Shape / socket | Vendor / model | Sets attributes | Operations | Reads |
|---|---|---|---|---|---|---|
| Nimbus | LiquidHandler, Instrument | 2x4 / NimbusPosition | Hamilton / Nimbus | | transfer! | |
| Cobra | LiquidHandler, Instrument | 2x1 / CobraSlot | ARI / Cobra | | transfer! | |
| Gilson | LiquidHandler, Instrument | 2x2 / GilsonSlot | Gilson / PlateMaster | | transfer! | |
| Mantis | LiquidHandler, Instrument | none | none | | transfer! | |
| Tempest | LiquidHandler, Instrument | none | none | | transfer! | |
| Epoch2 | PlateReader, Instrument | 1x1 / MicroPlateSlot | BioTek / Epoch2 | | record_read! | Absorbance, Fluorescence |
| Cytation5 | PlateReader, Instrument | 1x1 / MicroPlateSlot | BioTek / Cytation5 | | record_read! | Absorbance, Fluorescence |
| Cytation10 | PlateReader, Instrument | 1x1 / MicroPlateSlot | BioTek / Cytation10 | | record_read! | Absorbance, Fluorescence |
| SynergyH1 | PlateReader, Instrument | 1x1 / MicroPlateSlot | Biotek / Synergy H1 | | record_read! | Absorbance, Fluorescence |
| Scale | Instrument | none | Generic / scale | | record_read! | GrossMass |
| Freezer | Incubator, Instrument | none | none | Temperature | set_attribute! | |
| Refrigerator | Incubator, Instrument | none | none | Temperature | set_attribute! | |
| Incubator | Incubator, Instrument | 3x1 / IncubatorShelf | Thermo | Temperature, Humidity, CO2 | set_attribute! | |
| Autoclave | Incubator, Instrument | none | none | Temperature, Pressure | set_attribute! | |
| BioSpa | Incubator, Instrument | 4x1 / BioSpaDrawer | Agilent | Temperature, Humidity, CO2, LinearShaking | move_into!, set_attribute! | |
| Panopticon | Incubator | none | none | Temperature, Humidity, CO2 | set_attribute! | |
| ProFlex | ThermalCycler, Incubator, Instrument | 1x3 / ProFlexSlot | Thermo / ProFlex | Temperature | set_attribute! | |
| QuantStudio | ThermalCycler, Incubator, Instrument | 1x1 / QuantStudioSlot | Thermo / QuantStudio | Temperature | set_attribute! | |
| SimpliAmp | ThermalCycler, Incubator, Instrument | 1x3 / SimpliAmpSlot | Thermo / SimpliAmp | Temperature | set_attribute! | |
| PlateCrane | Instrument | 1x1 / MicroPlateSlot | Hudson / PlateCrane | | move_into! | |
| StackBase | Instrument | 1x2 / HudsonStack | Hudson / Stack Base | | | |
| CarouselBase | Instrument | 1x10 / HudsonStack | Hudson / Carousel Base | | | |

The places are `Lab`, `Room`, `Bench` and `Shelf` (no capabilities). Labware (bottles, tubes, plates, racks, wells) is not listed here: it arrives with the stock and the receiving flow.

### B2. Kinds the lab needs that do not exist

One row per kind. `Status`: **proposed** (needs a registration), **change** (an existing kind needs a different definition). The names are proposals; change them.

| Kind (proposed name) | What it is | Categories | Shape / socket | Vendor / model | Sets attributes | Operations | Reads | Status |
|---|---|---|---|---|---|---|---|---|
| ? Micropipette | handheld single-channel pipette; the lab has several sizes (0.1 µL to 5 mL in all) | Instrument | none | ? | | transfer! | | proposed |
| ? EightChannelPipette | handheld eight-channel pipette (used vertical or horizontal) | Instrument | none | ? | | transfer! | | proposed |
| ? SerologicalPipette | pipette with a controller, 5 to 50 mL | Instrument | none | ? | | transfer! | | proposed |
| ? GraduatedCylinder | 50 mL and above; not sterile | Instrument | none | ? | | transfer! | | proposed |
| ? | a person at the bench, if a person is a resource | ? | ? | ? | | ? | | ? |
| ? | | | | | | | | |

Questions this table cannot settle by itself:

- One kind per pipette size (p2, p20, p200, p1000) or one kind with a size on the unit?
- Is a pipette a CHESS instrument (so its ID is recorded on each transfer) or only a model name in the planner?
- Is the cylinder a place that holds liquid, an instrument, or both?

### B3. What may sit in what

For kinds that hold other kinds. The cost is the share of the container's room one item takes (1 means the whole slot).

| Container kind | Holds kind or category | Cost | Notes |
|---|---|---|---|
| ? | ? | ? | |

## Part C. Scheduling models

Pourfecto models a configuration of an instrument, not a physical unit: several configurations can belong to one unit, and one configuration can run on any of several identical units. This table links them. A new scheduling model for another type of instrument (a plate reader, an incubator) takes a row here with its own registry name.

| Registry | Configuration name | Physical kind it runs on | Status |
|---|---|---|---|
| pourfecto | nimbus | Nimbus | exists |
| pourfecto | nimbus_four_channel | Nimbus | exists |
| pourfecto | cobra | Cobra | exists |
| pourfecto | tempest | Tempest | exists |
| pourfecto | mantis | Mantis | exists |
| pourfecto | plate_master | Gilson | exists |
| pourfecto | eight_channel_vertical, eight_channel_horizontal, p1000_8_vertical, p1000_8_horizontal, p100_8_vertical, p100_8_horizontal, p10_8_vertical, p10_8_horizontal | no kind yet (B2) | exists |
| pourfecto | single_channel, p1000, p200, p20, p2 | no kind yet (B2) | exists |
| pourfecto | human | no kind | exists; a person weighing or measuring by hand |
| CHESSInventory, decision 192 | micropipette, serological, cylinder (bands, each a `human_configuration`) | no kind yet (B2) | exists |
| ? | | | |

## Part D. Observations to settle

- `Panopticon` is an instrument with no `Instrument` category, so category-based rules would miss it.
- `Mantis` and `Tempest` have no shape, socket or vendor, while a separate `LC3` kind carries the Mantis socket.
- Every handheld configuration in Pourfecto has no physical kind, so none of those can be a lane until B2 exists.
- The liquid handlers declare only `transfer!`; reads and attribute changes are not modeled for them.
