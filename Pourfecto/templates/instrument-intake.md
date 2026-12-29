# Instrument intake form

Fill in this form for one liquid handler and keep it in the instrument package. The person or agent who
writes the compiler reads it before writing code.

Mark every entry with one status:

- **confirmed**: someone who runs the instrument checked it, or it comes from a file known to run.
- **assumed**: a working guess. Write who made it and what would settle it.
- **unknown**: nobody has an answer yet. The compiler must not depend on it silently.

| Field | Value | Status | Source or note |
|---|---|---|---|
| Instrument name and model | | | |
| Control software and version | | | |
| Lab contact for questions | | | |

## Files from the vendor software

| Item | Location in the package | Status |
|---|---|---|
| An output file exported from the vendor software that is known to run on the instrument | | |
| The same protocol described in words (what it does, in order) | | |
| The format manual, if one exists (file name and the pages that matter) | | |
| A protocol that uses every action the instrument can do, if the vendor provides one | | |

## Deck

One row per deck position. The name is the name the control software uses.

| Position name in the software | Position name in Pourfecto | Labware it accepts | Name of each labware in the software | Status |
|---|---|---|---|---|
| | | | | |

Fixed items on the deck (tip racks, waste, wash station, stackers): what they are, which position, which
slot, whether the operator may move them.

## Tips and channels

| Field | Value | Status | Source or note |
|---|---|---|---|
| Number of channels | | | |
| Tip types and their volume | | | |
| Capacity of a channel (µL) | | | |
| Channels that move together or independently | | | |
| Spacing between channels (mm, and as wells of each labware kind) | | | |
| Channels that can reach each labware kind | | | |
| Tip reuse: tips are disposable, washed, or fixed | | | |

## Volumes

| Field | Value (µL) | Status | Source or note |
|---|---|---|---|
| Smallest aspirate | | | |
| Largest aspirate | | | |
| Smallest dispense | | | |
| Largest dispense | | | |
| Dead volume left in a tip after a dispense | | | |
| Safety margin added to an aspirate | | | |
| Decimal places the software accepts for a volume | | | |
| Accuracy and precision at the smallest volumes | | | |
| Can one aspirate feed several dispenses? How many? | | | |
| Liquid classes and what each is for | | | |

## Rules for tips and washing

| Question | Answer | Status |
|---|---|---|
| When must the tip be changed (new source, number of aspirations, a liquid class)? | | |
| When is a wash enough instead of a tip change? | | |
| What does a wash do, and how long does it take? | | |
| Can a tube or a well be re-aspirated after a dispense into it? | | |
| What happens to the liquid left in a tip at the end? | | |
| Where is waste discarded, and which position is it? | | |

## Movement and timing

| Action | Seconds | Status | Source or note |
|---|---|---|---|
| Change a tip (one change, however many channels) | | | |
| Wash | | | |
| Aspirate (one step) | | | |
| Dispense (one step) | | | |
| Travel between positions, if it matters | | | |

## Cost

| Item | Price | Status | Source or note |
|---|---|---|---|
| One tip | | | |
| One wash | | | |
| Operator time to load labware | | | |

## Operator rules

Anything the operator must do by hand: loading order, tubes that must be uncapped, plates that must be
sealed or unsealed, limits on how long a protocol may run, checks before starting.

## Open questions for the lab

List every field above marked **unknown** or **assumed**, with the question to ask and who can answer it.
