```@meta
EditURL = "../../../examples/in_place/in_place.jl"
```

# In-Place Transfers: Adjusting an Already-Seeded Plate

A target plate may already hold reagents in every well, and the next step is to
add something to each well, such as a pH adjustment or a stimulant, without
discarding the existing contents. Pourfecto calls this an **in-place
transfer**: the source and target are the same physical wells.

This example adds sodium hydroxide to every well of a filled plate to
neutralize pH, keeping the existing water and buffer.

```julia
using Pourfecto, CHESSCore, Unitful
```

## Reagents and labware

`existing_plate` represents the plate's current contents. `target_plate`
represents what each well should contain afterward: the same water and buffer,
plus the NaOH addition. Because `Well.stock` is a single mutable field, the
current and desired states of one physical plate are two `Labware` objects.
Pourfecto matches them as the same plate by labware name and well name, so both
are built with the same name.

```julia
water = string_to_component("water", Liquid)
buffer = string_to_component("buffer", Liquid)
naoh = string_to_component("naoh", Liquid)

existing_plate = build_location(loc"WP96", "assay_plate")
for w in vec(wells(existing_plate))
    w.stock = 150u"µL" * water + 50u"µL" * buffer
end

target_plate = build_location(loc"WP96", "assay_plate")
for w in vec(wells(target_plate))
    w.stock = 150u"µL" * water + 50u"µL" * buffer + 5u"µL" * naoh
end

naoh_reservoir = build_location(loc"DeepReservoir")
wells(naoh_reservoir)[1].stock = 100u"mL" * naoh

configs = ["single_channel_default", "eight_channel_horizontal_default", "plate_master_default"]
```

Each well holds 200 µL against a 400 µL capacity
(`CHESSCore.wellcapacity`), so there is room for the 5 µL addition. For
in-place wells Pourfecto checks the well capacity, not the declared target
total.

## A first attempt: forgetting to opt in

`existing_plate` and `target_plate` share the name `"assay_plate"`. Pourfecto
treats a source/target name collision as a likely mistake and rejects it unless
the call opts in:

```julia
try
    pourfecto([naoh_reservoir, existing_plate], [target_plate], configs)
catch e
    println(e)
end
```

## Setting up the in-place transfer

`allow_in_place=true` matches same-named labware. Pourfecto then pins each
existing well's content: it is forced to transfer its full existing quantity
into itself, so nothing is lost and no other well can draw from it. NaOH gets
priority `0` (must land exactly, no slack) because it is the only reagent being
dosed.

```julia
priority = PriorityDict("naoh" => UInt64(0))

pc = pourfecto([naoh_reservoir, existing_plate], [target_plate], configs;
    allow_in_place=true, priority=priority)
```

`transfers(pc)` is the source-by-target volume matrix; rows follow the order
sources were passed in: `[naoh_reservoir, existing_plate]`. For any well, the
existing-plate row shows its full 200 µL carried forward, and the
naoh_reservoir row shows 5 µL.

## Incomplete target declaration

Suppose the existing plate also holds a trace of a preservative that the target
omits by oversight:

```julia
preservative = string_to_component("preservative", Liquid)

existing_plate_2 = build_location(loc"WP96", "assay_plate_2")
for w in vec(wells(existing_plate_2))
    w.stock = 150u"µL" * water + 50u"µL" * buffer + 2u"µL" * preservative
end

target_plate_2 = build_location(loc"WP96", "assay_plate_2")
for w in vec(wells(target_plate_2))
    w.stock = 150u"µL" * water + 50u"µL" * buffer + 5u"µL" * naoh  # preservative omitted
end
```

`allow_in_place=true` is set correctly, but the problem is infeasible for the
reason described in the [priority example](priority.md): a reagent that no
target declares defaults to priority `0` (blocked), so its delivered amount
must equal its target amount, zero. The pin says the preservative's existing
2 µL must carry forward, and priority 0 says it must be zero. No alternate
source exists, so there is no silent shortfall, only a hard infeasibility that
Pourfecto's diagnostics recognize:

```julia
try
    pourfecto([naoh_reservoir, existing_plate_2], [target_plate_2], configs;
        allow_in_place=true, priority=priority)
catch e
    println(e)
end
```

To fix this, restate the full existing composition in the target.

```julia
target_plate_2_fixed = build_location(loc"WP96", "assay_plate_2")
for w in vec(wells(target_plate_2_fixed))
    w.stock = 150u"µL" * water + 50u"µL" * buffer + 2u"µL" * preservative + 5u"µL" * naoh
end

pc2 = pourfecto([naoh_reservoir, existing_plate_2], [target_plate_2_fixed], configs;
    allow_in_place=true, priority=priority)
```

## The general lesson

The target of an in-place well must restate its entire existing composition,
or give the omitted reagents an explicit nonzero priority if they may change.
Leaving a reagent out means "blocked", not "don't care". An empty target well
often has another source to fall back on when a reagent is blocked, which
produces a silent inaccuracy. An in-place well is pinned to its own content
with no alternative route, so the same mistake is a hard infeasibility.

---

*This page was generated using [Literate.jl](https://github.com/fredrikekre/Literate.jl).*

