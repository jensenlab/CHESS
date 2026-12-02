# Our lab, in plain words

One row per physical thing. Write it the way you'd say it to a new person.
Don't worry about CHESS kinds, vendors or anything technical; leave a cell blank if you don't know.

| What it is | What we call it | Where it is | Notes |
|---|---|---|---|
| Lab | Lab | | the root of the entire tree |
| Room | Culture Room | Lab | A room within the lab |
| Room | Robot Room | Lab | A room within the lab |
| Room | Hallway | Lab | A hallway connecting the lab to the culture and robot rooms |
| Bench | Main Bench | Lab | |
| Bench | Chemical Bench | Lab | |
| Bench | Equipment Bench | Lab | |
| Bench | Front Bench | Lab | |
| Shelf | Main Chemicals | Chemical Bench | |
| Shelf | Phenotyping Chemicals | Chemical Bench | |
| Shelf | Salts and Metals | Main Chemicals | |
| Shelf | Carbon Sources | Main Chemicals | |
| Shelf | Agar and Media | Main Chemicals | |
| Shelf | Amino Acids | Main Chemicals | |
| Shelf | Miscellaneous | Main Chemicals | |
| Shelf | Carbon Sources | Phenotyping Chemicals | |
| Shelf | Salts and Metals | Phenotyping Chemicals | |
| Shelf | Amino Acids | Phenotyping Chemicals | |
| Shelf | Vitamins | Phenotyping Chemicals | |
| BiosafetyCabinet | Biosafety Cabinet | Culture Room | |
| CO2Incubator | Upper CO2 Incubator | Culture Room | |
| CO2Incubator | Lower CO2 Incubator | Culture Room | |
| Bench | Bench | Culture Room | |
| PlateMaster | PlateMaster A | Culture Room | platemaster in culture room |
| AnaerobicChamber | Anaerobic Chamber | Culture Room | |
| Bench | Robot Enclosure | Robot Room | holds a bench with two robots |
| Cobra | Cobra | Robot Enclosure | |
| Nimbus | Nimbus | Robot Enclosure | |
| Freezer | -20 Freezer | Hallway | |
| Refrigerator | Main Refrigerator | Hallway | |
| UltraLowFreezer | -80 Freezer | Hallway | |
| Refrigerator | Media Refrigerator | Lab | |
| Minifridge | Left Minifridge | Robot Room | |
| Minifridge | Right Minifridge | Robot Room | |
| Mantis | Mantis | Front Bench | mantis instrument |
| MilliQStation | MilliQ Water | Chemical Bench | |
| FumeHood | Fume Hood | Chemical Bench | |
| Microwave | Microwave | Chemical Bench | |
| PrecisionBalance | Precision Balance | Chemical Bench | instrument |
| Balance | Standard balance | Chemical Bench | instrument |
| HeatStirPlate | Heated Stir Plate | Chemical Bench | instrument |
| StirPlate | Stir Plate | Chemical Bench | instrument |
| pHMeter | pH Meter | Chemical Bench | instrument |
| PlateMaster | PlateMaster B | Equipment Bench | Platemaster in main lab |
| CentrifugeST8R | ST 8R Centrifuge | Equipment Bench | |
| CentrifugeXPro | X Pro Centrifuge | Equipment Bench | |
| ShakingIncubator | MaxQ 4450 Shaking Incubator | Equipment Bench | |
| PanopticonChamber | Panopticon | Lab | enclosure for panopticon instruments |
| PlateCrane | Plate Crane | Panopticon | robotic arm inside panopticon |
| PlateCarousel | Carousel | Panopticon | plate stack (10 x 15) |
| PlateStack | Stack | Panopticon | extra plate stack (2 x 15) |
| SynergyH1 | Synergy H1 L | Panopticon | left synergy |
| SynergyH1 | Synergy H1 R | Panopticon | right synergy |
| BioSpa | Biospa 1 | Robot Room | automated incubator |
| Cytation5 | Cytation 5 | Robot Room | plate reader connected to biospa 1 |
| BioSpa | Biospa 2 | Lab | automated incubator |
| Cytation10 | Cytation 10 | Lab | plate reader connected to biospa 2 |
| Epoch2 | Epoch 2 | Robot Room | plate reader |
| | | | |

## Decisions

- The first column is the registry kind name where one exists.
- `Scale` is renamed `Balance`. `Gilson` is renamed `PlateMaster`, after the lab's name and Pourfecto's `plate_master`.
- `BioSpa`, `Cobra` and `Nimbus` keep their names. `Mantis` keeps its name and gains vendor Formulatrix, a shape and a socket; the `LC3` socket folds into it.
- The Carousel is one unit: a rotating platform holding 10 stacks of 15 plates. It is modeled like labware whose sockets are plates (10 x 15 positions). The Stack is the same with 2 x 15. `CarouselBase` and `StackBase` are reworked as `PlateCarousel` and `PlateStack`.
- The old `Panopticon` kind is removed. The enclosure is an `AnaerobicChamber` named Panopticon, holding the Plate Crane, Carousel, Stack and the two Synergy H1 readers.
- New instrument kinds: `CO2Incubator` (Temperature, Humidity, CO2), `AnaerobicChamber`, `Microwave`, `HeatStirPlate` (Temperature), `StirPlate`, `pHMeter` (reads pH), `MilliQStation`.
- New place kinds: `BiosafetyCabinet`, `FumeHood`. The Hallway is a `Room`.
- Biospa 1 with Cytation 5, and Biospa 2 with Cytation 10, are connected pairs. This is a note only and has no structure.

Deferred: handheld pipettes, cylinders.
