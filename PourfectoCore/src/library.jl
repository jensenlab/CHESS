## Lab data: the liquid-handling facet of head products and the Pourfecto settings of a lab

const actuator_choices = (continuous = ContinuousActuator, discrete = DiscreteActuator)
const repeater_choices = (single = SingleRepeater, multi = MultiRepeater)

"""
    PistonGroup(count, actuator, repeater, aspirate, dispense, dead_pad, precision=missing)

`count` identical pistons of a head: their `actuator` (`:continuous` or `:discrete`), `repeater` style
(`:single` or `:multi`), the `(minimum, maximum)` volumes they aspirate and dispense, the `dead_pad`
factor and, when the head's data gives one, the reported dispense [`Precision`](@ref). Part of
[`LiquidHandling`](@ref).
"""
struct PistonGroup
    count::Int
    actuator::Symbol
    repeater::Symbol
    aspirate::Tuple{Unitful.Volume,Unitful.Volume}
    dispense::Tuple{Unitful.Volume,Unitful.Volume}
    dead_pad::Float64
    precision::Union{Missing,Precision}
end
PistonGroup(count,actuator,repeater,aspirate,dispense,dead_pad) = PistonGroup(count,actuator,repeater,aspirate,dispense,dead_pad,missing)

"""
    ChannelBank(shape, capacity, connects, pitch=missing)

The channels of a head in one direction: an array of `shape` (one or two sizes, as the head hangs at
rotation 0) of identical channels of `capacity`. `connects` says which pistons reach which channels:
`:all` (every piston reaches every channel) or `:identity` (piston `i` reaches channel `i`). `pitch` is the
distance between neighbouring channels, in both directions of a two-dimensional array; it is `missing` when it
is not recorded, and a bank of one channel has none. The labware rules that follow from geometry need it, see
[`LabwareEntry`](@ref).
"""
struct ChannelBank
    shape::Vector{Int}
    capacity::Unitful.Volume
    connects::Symbol
    pitch::Union{Missing,Unitful.Length}
end
ChannelBank(shape,capacity,connects) = ChannelBank(shape,capacity,connects,missing)

Base.length(b::ChannelBank) = prod(b.shape)
Base.:(==)(a::ChannelBank,b::ChannelBank) = a.shape == b.shape && a.capacity == b.capacity && a.connects == b.connects && isequal(a.pitch,b.pitch)
Base.hash(b::ChannelBank,h::UInt) = hash((b.shape,b.capacity,b.connects,b.pitch),h)

"""
    LiquidHandling(model, pistons, aspirate, dispense, routing)

The liquid-handling description of a head product, as Pourfecto needs it: the instrument `model` (the name of
an [`InstrumentModel`](@ref) subtype) that schedules it, its [`PistonGroup`](@ref)s, its aspirate
[`ChannelBank`](@ref), its dispense bank (`missing` when it is the same as the aspirate bank) and the
`routing` between the aspirate and dispense channels: `:identity` (aspirate channel `i` is dispense channel
`i`, the same nozzle or tip) or `:all` (every aspirate channel reaches every dispense channel).

A head product carries it as the `[liquid_handling]` table of its data file. Pistons and channels are read
as they hang at rotation 0; a head installed with a quarter-turn mount rotation has its channel array
transposed. [`Head`](@ref) values are built from it by [`Head(::CHESSCore.HeadProduct, ::Int)`](@ref).

```toml
[liquid_handling]
model = "Cobra"
routing = "identity"
[[liquid_handling.pistons]]
count = 4
actuator = "continuous"
repeater = "multi"
aspirate_min = "25 µL"
aspirate_max = "800 µL"
dispense_min = "0.3 µL"
dispense_max = "800 µL"
dead_pad = 1.125
[liquid_handling.aspirate]
shape = [4]
capacity = "1000 µL"
connects = "identity"
pitch = "9 mm"
[liquid_handling.source]
kind = "estimate"
origin = "values of the former Pourfecto head definition"
```

Add a `[liquid_handling.dispense]` table, with the same keys as `aspirate`, when the dispense channels differ.
Give the `pitch` of a bank of several channels: the labware rules that follow from geometry compare it with the well
pitch of a plate.

A piston group that moves liquid may carry the reported dispense precision of its pistons as a
`[liquid_handling.pistons.precision]` value group: `volumes_ul` (positive, strictly increasing) and `cvs`
(the coefficient of variation of one dispense of each volume, as a fraction), with a `source` table.
See [`Precision`](@ref).

```toml
[liquid_handling.pistons.precision]
volumes_ul = [25.0, 1000.0]
cvs = [0.02, 0.02]
[liquid_handling.pistons.precision.source]
kind = "estimate"
origin = "average CV of 2% over the volume range, from a 2011 article"
```
"""
struct LiquidHandling <: CHESSCore.Facet
    model::String
    pistons::Vector{PistonGroup}
    aspirate::ChannelBank
    dispense::Union{Missing,ChannelBank}
    routing::Symbol
end

dispense_bank(lh::LiquidHandling) = ismissing(lh.dispense) ? lh.aspirate : lh.dispense

function read_piston_group(t::CHESSCore.Fields)
    count = CHESSCore.read_integer(t,"count";default=1)
    actuator = CHESSCore.read_choice(t,"actuator",keys(actuator_choices);required=true)
    repeater = CHESSCore.read_choice(t,"repeater",keys(repeater_choices);required=true)
    limits = [CHESSCore.read_quantity(t,k,u"µL";required=true) for k in ("aspirate_min","aspirate_max","dispense_min","dispense_max")]
    dead_pad = _read_number(t,"dead_pad";default=1.0)
    PistonGroup(count,actuator,repeater,(limits[1],limits[2]),(limits[3],limits[4]),dead_pad,read_precision(t))
end

function _read_number_list(t::CHESSCore.Fields,key::AbstractString)
    v = CHESSCore._take(t,key)
    v === missing && CHESSCore.fail(t,key,"required field is missing")
    (v isa AbstractVector && !isempty(v) && all(x -> x isa Real,v)) ||
        CHESSCore.fail(t,key,"must be a non-empty array of numbers, got $(repr(v))")
    Float64.(v)
end

# the `precision` value group of a piston group, or `missing` when it has none
function read_precision(t::CHESSCore.Fields)
    g = CHESSCore.read_group(t,"precision")
    g === missing && return missing
    volumes = _read_number_list(g.fields,"volumes_ul")
    cvs = _read_number_list(g.fields,"cvs")
    try
        Precision(volumes,cvs,sprint(show,g.source))
    catch e
        e isa ArgumentError || rethrow()
        CHESSCore.fail(g.fields,nothing,e.msg)
    end
end

function _read_number(t::CHESSCore.Fields,key::AbstractString;default)
    v = CHESSCore._take(t,key)
    v === missing && return default
    v isa Real || CHESSCore.fail(t,key,"must be a number, got $(repr(v))")
    Float64(v)
end

function _read_int_pair(t::CHESSCore.Fields,key::AbstractString;count::UnitRange{Int},required::Bool=true)
    v = CHESSCore._take(t,key)
    if v === missing
        required && CHESSCore.fail(t,key,"required field is missing")
        return missing
    end
    (v isa AbstractVector && length(v) in count && all(x -> x isa Integer && x >= 1,v)) ||
        CHESSCore.fail(t,key,"must be $(count.start == count.stop ? count.start : "$(count.start) to $(count.stop)") positive integers, got $(repr(v))")
    Int.(v)
end

function read_channel_bank(t::CHESSCore.Fields)
    shape = _read_int_pair(t,"shape";count=1:2)
    capacity = CHESSCore.read_quantity(t,"capacity",u"µL";required=true)
    connects = CHESSCore.read_choice(t,"connects",(:all,:identity);required=true)
    pitch = CHESSCore.read_quantity(t,"pitch",u"mm")
    ismissing(pitch) || prod(shape) > 1 || CHESSCore.fail(t,"pitch","a bank of one channel has no pitch")
    ismissing(pitch) || pitch > zero(pitch) || CHESSCore.fail(t,"pitch","must be positive")
    ChannelBank(shape,capacity,connects,pitch)
end

function CHESSCore.parse_facet(::Type{LiquidHandling},r::CHESSCore.Fields)
    model = CHESSCore.read_string(r,"model")
    pistons = PistonGroup[read_piston_group(t) for t in CHESSCore.read_tables(r,"pistons";required=true)]
    aspirate = read_channel_bank(CHESSCore.read_table(r,"aspirate";required=true))
    d = CHESSCore.read_table(r,"dispense")
    dispense = d === missing ? missing : read_channel_bank(d)
    routing = coalesce(CHESSCore.read_choice(r,"routing",(:identity,:all)),:identity)
    LiquidHandling(model,pistons,aspirate,dispense,routing)
end

function CHESSCore.validate(lh::LiquidHandling)
    haskey(INSTRUMENT_TYPES,lh.model) ||
        throw(ArgumentError("liquid_handling model \"$(lh.model)\" is not an instrument model; models: $(join(sort!(collect(keys(INSTRUMENT_TYPES))),", "))"))
    isempty(lh.pistons) && throw(ArgumentError("liquid_handling needs at least one piston group"))
    all(g -> g.count >= 1,lh.pistons) || throw(ArgumentError("every piston group needs a count of at least 1"))
    np = sum(g.count for g in lh.pistons)
    for (direction,bank) in (("aspirate",lh.aspirate),("dispense",dispense_bank(lh)))
        bank.connects == :identity && np != length(bank) &&
            throw(ArgumentError("$direction channels connect one to one, but the head has $np pistons and $(length(bank)) channels"))
    end
    lh.routing == :identity && length(lh.aspirate) != length(dispense_bank(lh)) &&
        throw(ArgumentError("identity routing needs as many aspirate channels ($(length(lh.aspirate))) as dispense channels ($(length(dispense_bank(lh))))"))
end

# the shape of a channel array as it hangs after `rotation` degrees of mount rotation
function rotated_shape(shape::Vector{Int},rotation::Integer)
    length(shape) == 2 && mod(rotation,180) == 90 ? [shape[2],shape[1]] : shape
end

connection_mask(connects::Symbol,pistons::Int,channels::Int) =
    connects == :all ? trues(pistons,channels) : BitMatrix(Matrix{Bool}(CartesianIndices((pistons,channels)) .|> I -> I[1] == I[2]))

"""
    Head(product::CHESSCore.HeadProduct, rotation::Integer=0)

The Pourfecto [`Head`](@ref) described by the [`LiquidHandling`](@ref) facet of `product`, mounted with a
rotation of `rotation` degrees. Throws `ArgumentError` if the product has no such facet.
"""
function Head(product::CHESSCore.HeadProduct,rotation::Integer=0)
    lh = CHESSCore.facet(product,:liquid_handling)
    lh isa LiquidHandling || throw(ArgumentError("head product \"$(product.name)\" has no liquid_handling facet"))
    I = INSTRUMENT_TYPES[lh.model]
    pistons = Piston[]
    for g in lh.pistons
        A, R = actuator_choices[g.actuator], repeater_choices[g.repeater]
        append!(pistons,fill(Piston{A,R}(g.aspirate,g.dispense,g.dead_pad,g.precision),g.count))
    end
    np = length(pistons)
    channels(b) = fill(Channel(b.capacity),rotated_shape(b.shape,rotation)...)
    d = dispense_bank(lh)
    na, nd = length(lh.aspirate), length(d)
    routing = lh.routing == :all ? trues(na,nd) : connection_mask(:identity,na,nd)
    Head{I}(pistons,channels(lh.aspirate),connection_mask(lh.aspirate.connects,np,na),
        channels(d),connection_mask(d.connects,np,nd),routing,product)
end

## Deck layouts, run settings and plate names

"""
    DeckPositionSpec(name, slots, role, shape, cell, grid, kind)

One deck position of a [`PourfectoSettings`](@ref): its `name` (the name instrument files give it), the
instrument `slots` it covers (one slot, whose fixture's own slots are the positions of a rack, or several
instrument slots), whether it is a `:source`, a `:destination` or `:both`, its plotting `shape`, its `cell`
`(row, column)` in the deck array, an optional `grid` `(rows, columns)` that overrides the arrangement of
its slots, and its `kind`: `:constrained` (admits the labware its slots hold that the head can operate),
`:unconstrained` (any labware, any number) or `:empty` (a fixture, such as a tip rack, that holds nothing).
"""
struct DeckPositionSpec
    name::String
    slots::Vector{String}
    role::Symbol
    shape::String
    cell::Tuple{Int,Int}
    grid::Union{Missing,Tuple{Int,Int}}
    kind::Symbol
end

"""
    ReservedSpec(position, slot, labware, name, waste)

A fixture a [`PourfectoSettings`](@ref) reserves in `slot` of the deck position called `position`: a tube of
the `labware` product called `name`. A fixture nested in a rack cannot be installed in a CHESS
configuration, so the settings name it. `waste` marks the blowout target.
"""
struct ReservedSpec
    position::String
    slot::Int
    labware::String
    name::String
    waste::Bool
end

"""
    PourfectoDeck

A deck layout: the CHESS `InstrumentConfiguration` it names (whose instrument product gives the deck
slots and whose mounted head gives the [`LiquidHandling`](@ref) facet), the deck positions that map the slots to
Pourfecto's, and the reserved fixtures. The run settings and plate names of a lab refer to a layout and do not
change it, so a layout fixed by the manufacturer is written once, in the public library, and a layout that a lab
arranges is written by that lab. Fields: `name`, `description`, `configuration`, `tracked`, `deck_size`,
`positions`, `reserved`.

Data file (`pourfecto_decks/example.toml` of a library):

```toml
description = "Example liquid handler"
configuration = "example"
tracked = true

[deck]
size = [1, 2]

[[position]]
name = "Plate position"
slots = ["plate_position"]
role = "both"
shape = "rectangle"
cell = [1, 1]

[[position]]
name = "Tube rack"
slots = ["rack_position"]
role = "source"
shape = "circle"
cell = [1, 2]

[[reserved]]
position = "Tube rack"
slot = 1
labware = "Conical50"
name = "ExampleWasteConical"
waste = true
```

A position with `kind = "unconstrained"` or `kind = "empty"` needs no `slots`. With `tracked = false` the
configuration is not linked to its instrument product, as for a hand-held pipette on a bench.
"""
struct PourfectoDeck <: CHESSCore.RegistryEntry
    name::String
    description::String
    configuration::CHESSCore.InstrumentConfiguration
    tracked::Bool
    deck_size::Tuple{Int,Int}
    positions::Vector{DeckPositionSpec}
    reserved::Vector{ReservedSpec}
end

CHESSCore.registry_name(::Type{PourfectoDeck}) = :pourfecto_decks

"""
    PlateNames

The names that the control software of an instrument gives to kinds of labware, such as `"96 Costar"` for `WP96`.
They must match the plate library installed on the machine, so they belong to a lab and not to a deck. Fields:
`name`, `description`, `names`.

Data file (`plate_names/example.toml`):

```toml
description = "Plate names of the example installation"

[names]
WP96 = "96 well plate"
```
"""
struct PlateNames <: CHESSCore.RegistryEntry
    name::String
    description::String
    names::Dict{String,String}
end

CHESSCore.registry_name(::Type{PlateNames}) = :plate_names

"""
    PourfectoSettings

The run settings of one instrument configuration: the [`PourfectoDeck`](@ref) it runs on, the instrument
`settings` and, optionally, the [`PlateNames`](@ref) its instrument files use. The entry name is the name the
configuration is registered under in [`configurations`](@ref). Fields: `name`, `description`, `deck`,
`plate_names`, `settings`.

Data file (`pourfecto_settings/example.toml`):

```toml
description = "Run settings of the example liquid handler"
deck = "example"
plate_names = "example"

[settings]
max_tip_use = 10
```

A file path is not a run setting. It belongs to the machine the instrument runs on and is stored with
[`set_cobra_path!`](@ref) and its relatives.
"""
struct PourfectoSettings <: CHESSCore.RegistryEntry
    name::String
    description::String
    deck::PourfectoDeck
    plate_names::Union{Missing,PlateNames}
    settings::Dict{String,Any}
end

CHESSCore.registry_name(::Type{PourfectoSettings}) = :pourfecto_settings

function _read_free_table(r::CHESSCore.Fields,key::AbstractString)
    t = CHESSCore.read_table(r,key)
    t === missing && return Dict{String,Any}()
    union!(t.used,keys(t.table))
    Dict{String,Any}(t.table)
end

function CHESSCore.parse_entry(::Type{PourfectoDeck},name::String,r::CHESSCore.Fields)
    description = CHESSCore.read_string(r,"description")
    configuration = CHESSCore.read_reference(r,"configuration",CHESSCore.InstrumentConfiguration)
    tracked = CHESSCore.read_bool(r,"tracked";default=true)
    deck = CHESSCore.read_table(r,"deck";required=true)
    size = Tuple(_read_int_pair(deck,"size";count=2:2))
    positions = DeckPositionSpec[]
    for t in CHESSCore.read_tables(r,"position";required=true)
        kind = coalesce(CHESSCore.read_choice(t,"kind",(:constrained,:unconstrained,:empty)),:constrained)
        slots = CHESSCore.read_strings(t,"slots";required=kind == :constrained)
        role = coalesce(CHESSCore.read_choice(t,"role",(:source,:destination,:both)),:both)
        grid = _read_int_pair(t,"grid";count=2:2,required=false)
        push!(positions,DeckPositionSpec(CHESSCore.read_string(t,"name"),slots,role,CHESSCore.read_string(t,"shape"),
            Tuple(_read_int_pair(t,"cell";count=2:2)),grid === missing ? missing : Tuple(grid),kind))
    end
    reserved = ReservedSpec[]
    for t in coalesce(CHESSCore.read_tables(r,"reserved"),CHESSCore.Fields[])
        push!(reserved,ReservedSpec(CHESSCore.read_string(t,"position"),CHESSCore.read_integer(t,"slot";required=true),
            CHESSCore.read_string(t,"labware"),CHESSCore.read_string(t,"name"),CHESSCore.read_bool(t,"waste")))
    end
    PourfectoDeck(name,description,configuration,tracked,size,positions,reserved)
end

function CHESSCore.parse_entry(::Type{PlateNames},name::String,r::CHESSCore.Fields)
    description = CHESSCore.read_string(r,"description")
    names = Dict{String,String}(k => string(v) for (k,v) in _read_free_table(r,"names"))
    PlateNames(name,description,names)
end

function CHESSCore.parse_entry(::Type{PourfectoSettings},name::String,r::CHESSCore.Fields)
    description = CHESSCore.read_string(r,"description")
    deck = CHESSCore.read_reference(r,"deck",PourfectoDeck)
    plate_names = CHESSCore.read_reference(r,"plate_names",PlateNames;required=false)
    PourfectoSettings(name,description,deck,plate_names,_read_free_table(r,"settings"))
end

function CHESSCore.validate(d::PourfectoDeck)
    rows, cols = d.deck_size
    seen = Set{Tuple{Int,Int}}()
    for p in d.positions
        (1 <= p.cell[1] <= rows && 1 <= p.cell[2] <= cols) ||
            throw(ArgumentError("position \"$(p.name)\" is at cell $(p.cell), outside the $rows × $cols deck"))
        p.cell in seen && throw(ArgumentError("two positions are at cell $(p.cell) of the deck"))
        push!(seen,p.cell)
    end
    length(seen) == rows*cols || throw(ArgumentError("the $rows × $cols deck has $(length(seen)) positions; every cell needs one"))
    allunique(p.name for p in d.positions) || throw(ArgumentError("position names must be unique"))
    for r in d.reserved
        any(p -> p.name == r.position,d.positions) ||
            throw(ArgumentError("reserved fixture \"$(r.name)\" is in position \"$(r.position)\", which the deck does not have"))
    end
    count(r -> r.waste,d.reserved) <= 1 || throw(ArgumentError("at most one reserved fixture can be the waste target"))
    hs = CHESSCore.heads(d.configuration)
    length(hs) == 1 || throw(ArgumentError("configuration \"$(d.configuration.name)\" has $(length(hs)) heads; a Pourfecto configuration needs exactly one"))
end

## Labware entries

"""
    DirectionUse(archetype, kwargs, height)

How an instrument model uses one labware in one direction: the mask `archetype` (`:sliding_window` or `:blanket`),
the keyword arguments `kwargs` of the mask (`v_spacing`, `h_spacing`, `v_out` and `h_out` of
[`sliding_window_mask`](@ref); none for a blanket) and the `height` of the aspirate or dispense, or `missing` when
none is recorded. Part of a [`LabwareEntry`](@ref).
"""
struct DirectionUse
    archetype::Symbol
    kwargs::NamedTuple
    height::Union{Missing,Unitful.Length}
end

"""
    LabwareEntry

The use of one labware product on one instrument model, written out: an instrument model uses a labware only when an
entry opts it in. Geometry never admits labware: a labware that fits a deck position and whose wells line up with the
channels is still not used until an entry says so. [`suggest_labware_entry`](@ref) proposes an entry from the head
pitch and the well pitch for a person to review.

Fields: `name`, `description`, `model`, `labware`, `aspirate`, `dispense` and `source`. The model is the name of an
[`InstrumentModel`](@ref) subtype and `labware` the `CHESSCore.LabwareProduct` it opts in. The
[`DirectionUse`](@ref) of each direction is `missing` when the model does not use the labware that way. The entry is named
`<model>_<labware>`, so two libraries that write the same entry differently stop the loader. The `source` says where
the values come from: a document, a measurement or an estimate.

Data file (`labware_entries/Cobra_Corning3370.toml`):

```toml
description = "Corning3370 on the Cobra"
model = "Cobra"
labware = "Corning3370"

[aspirate]
archetype = "sliding_window"  # the default; "blanket" lets every channel reach the one well
v_spacing = 1                 # wells between neighbouring channels, down the rows (default 1)
h_spacing = 1                 # and along the columns (default 1)

[dispense]
v_out = true                  # the channels may hang over the edge of the plate vertically
height = "2 mm"               # optional; written only when it has been checked

[source]
kind = "estimate"
origin = "the plate was used on the instrument in 2026"
```

`v_spacing`, `h_spacing`, `v_out` and `h_out` are the keywords of [`sliding_window_mask`](@ref). A library can add
entries for its own labware, or for labware of another library, in its own `labware_entries` directory. The entries of all
loaded libraries add up.
"""
struct LabwareEntry <: CHESSCore.RegistryEntry
    name::String
    description::String
    model::String
    labware::CHESSCore.LabwareProduct
    aspirate::Union{Missing,DirectionUse}
    dispense::Union{Missing,DirectionUse}
    source::CHESSCore.Source
end

CHESSCore.registry_name(::Type{LabwareEntry}) = :labware_entries

function _read_flag(t::CHESSCore.Fields,key::AbstractString)
    v = CHESSCore._take(t,key)
    v === missing && return false
    v isa Bool || CHESSCore.fail(t,key,"must be true or false, got $(repr(v))")
    v
end

function _read_direction_use(r::CHESSCore.Fields,direction::AbstractString)
    t = CHESSCore.read_table(r,direction)
    t === missing && return missing
    archetype = coalesce(CHESSCore.read_choice(t,"archetype",(:sliding_window,:blanket)),:sliding_window)
    kwargs = (;)
    if archetype == :sliding_window
        for key in ("v_spacing","h_spacing")
            n = CHESSCore.read_integer(t,key;default=1)
            n >= 1 || CHESSCore.fail(t,key,"must be at least 1")
            kwargs = merge(kwargs,NamedTuple{(Symbol(key),)}((n,)))
        end
        for key in ("v_out","h_out")
            kwargs = merge(kwargs,NamedTuple{(Symbol(key),)}((_read_flag(t,key),)))
        end
    end
    height = CHESSCore.read_quantity(t,"height",u"mm")
    ismissing(height) || height >= zero(height) || CHESSCore.fail(t,"height","must not be negative")
    DirectionUse(archetype,kwargs,height)
end

function CHESSCore.parse_entry(::Type{LabwareEntry},name::String,r::CHESSCore.Fields)
    description = CHESSCore.read_string(r,"description")
    model = CHESSCore.read_string(r,"model")
    haskey(INSTRUMENT_TYPES,model) ||
        CHESSCore.fail(r,"model","\"$model\" is not an instrument model; models: $(join(sort!(collect(keys(INSTRUMENT_TYPES))),", "))")
    labware = CHESSCore.read_reference(r,"labware",CHESSCore.LabwareProduct)
    aspirate = _read_direction_use(r,"aspirate")
    dispense = _read_direction_use(r,"dispense")
    LabwareEntry(name,description,model,labware,aspirate,dispense,CHESSCore.read_source(r))
end

function CHESSCore.validate(e::LabwareEntry)
    e.name == "$(e.model)_$(e.labware.name)" ||
        throw(ArgumentError("a labware entry is named <model>_<labware>, so \"$(e.model)_$(e.labware.name)\", not \"$(e.name)\""))
    ismissing(e.aspirate) && ismissing(e.dispense) &&
        throw(ArgumentError("labware entry \"$(e.name)\" opts the labware in for no direction; add an [aspirate] or a [dispense] table"))
end

# The mask rules of the loaded labware entries, by model name. Cleared whenever a library is loaded.
const entry_rule_cache = Dict{String,Union{Nothing,Vector{MaskRule}}}()

"""
    labware_entries(model::AbstractString) -> Vector{LabwareEntry}

The loaded [`LabwareEntry`](@ref)s for the instrument model called `model`, sorted by name.
"""
labware_entries(model::AbstractString) = sort!([e for e in CHESSCore.entries(LabwareEntry) if e.model == model];by = e -> e.name)

"""
    labware_entry(model::AbstractString, labware::AbstractString) -> Union{LabwareEntry,Nothing}

The entry that opts the labware product called `labware` in on the instrument model `model`, or `nothing`.
"""
function labware_entry(model::AbstractString,labware::AbstractString)
    name = "$(model)_$(labware)"
    haskey(CHESSCore.registry(LabwareEntry).entries,name) ? CHESSCore.lookup_entry(LabwareEntry,name) : nothing
end

"""
    entry_rules(model::AbstractString) -> Union{Vector{MaskRule},Nothing}

The [`MaskRule`](@ref)s of every loaded [`LabwareEntry`](@ref) for the instrument model called `model`, or `nothing`
when none is loaded.
"""
function entry_rules(model::AbstractString)
    get!(entry_rule_cache,String(model)) do
        entries = labware_entries(model)
        isempty(entries) && return nothing
        rules = MaskRule[]
        for e in entries, (direction,use) in ((:aspirate,e.aspirate),(:dispense,e.dispense))
            ismissing(use) || push!(rules,MaskRule(Set([Symbol(e.labware.name)]),direction,use.archetype,use.kwargs))
        end
        rules
    end
end

mask_rules(::Type{I}) where {I<:InstrumentModel} = entry_rules(string(nameof(I)))

## Suggesting labware entries

"""
    suggest_labware_entry(head::CHESSCore.HeadProduct, labware::CHESSCore.LabwareProduct; rotations=(0,)) -> Union{LabwareEntry,Nothing}

Propose a [`LabwareEntry`](@ref) for `labware` on the instrument model of the head product `head`, from the pitch of
the channels of the head and the pitch of the wells of the labware: the channels must land on whole wells, so a 9 mm
head reaches every well of a 96-well plate and every other well and row of a 384-well plate, and the entry's spacing
says how many wells apart the channels are. A head of one channel reaches any well grid. The suggestion allows both
directions with a sliding window and no overhang; it is returned as an entry that is not registered. `rotations` are
the mount rotations of the head the lab uses, such as `(0, 90)` for an eight-channel pipette held both ways.

Returns `nothing` when geometry shows no way for the head to reach the labware: it has a single well, the pitch of the
channels or of the wells is not recorded, or the channels do not land on whole wells.

A suggestion is only a starting point. It is not used until a person has reviewed it, confirmed that it works on the
instrument, and written it as a data file with its source, see [`labware_entry_toml`](@ref).
"""
function suggest_labware_entry(head::CHESSCore.HeadProduct,labware::CHESSCore.LabwareProduct;rotations=(0,))
    lh = CHESSCore.facet(head,:liquid_handling)
    lh isa LiquidHandling || throw(ArgumentError("head product \"$(head.name)\" has no liquid_handling facet"))
    l = CHESSCore.without_geometry_warnings() do
        CHESSCore.build_location(labware,"probe")
    end
    heads = [Head(head,r) for r in rotations]
    uses = Dict{Symbol,Union{Missing,DirectionUse}}(:aspirate => missing,:dispense => missing)
    for direction in (:aspirate,:dispense)
        spacings = [grid_spacing(h,l,direction) for h in heads]
        any(isnothing,spacings) && continue
        # a spacing counts along a dimension only for a head with channels there
        function along(key,dim)
            vs = unique([s[key] for (s,h) in zip(spacings,heads) if compute_mask_sizes(h,l,direction)[1][dim] > 1])
            isempty(vs) ? 1 : (length(vs) == 1 ? only(vs) : nothing)
        end
        v, w = along(:v_spacing,1), along(:h_spacing,2)
        (isnothing(v) || isnothing(w)) && continue
        uses[direction] = DirectionUse(:sliding_window,(v_spacing = v,h_spacing = w,v_out = false,h_out = false),missing)
    end
    ismissing(uses[:aspirate]) && ismissing(uses[:dispense]) && return nothing
    model = lh.model
    LabwareEntry("$(model)_$(labware.name)","$(labware.name) on the $model",model,labware,uses[:aspirate],uses[:dispense],
        CHESSCore.EstimateSource("suggested from the channel pitch of $(head.name) and the well pitch of $(labware.name); not reviewed"))
end

"""
    suggest_labware_entries(head::CHESSCore.HeadProduct; rotations=(0,)) -> Vector{LabwareEntry}

[`suggest_labware_entry`](@ref) for every loaded labware product that has no entry yet for the model of `head`, leaving
out those with no suggestion.
"""
function suggest_labware_entries(head::CHESSCore.HeadProduct;rotations=(0,))
    lh = CHESSCore.facet(head,:liquid_handling)
    lh isa LiquidHandling || throw(ArgumentError("head product \"$(head.name)\" has no liquid_handling facet"))
    suggestions = LabwareEntry[]
    for p in CHESSCore.entries(CHESSCore.LabwareProduct)
        isnothing(labware_entry(lh.model,p.name)) || continue
        s = suggest_labware_entry(head,p;rotations)
        isnothing(s) || push!(suggestions,s)
    end
    suggestions
end

"""
    labware_entry_toml(entry::LabwareEntry) -> String

The text of the data file for `entry`, to review and save as `labware_entries/<name>.toml` of a library.
"""
function labware_entry_toml(e::LabwareEntry)
    io = IOBuffer()
    println(io,"description = ",repr(e.description))
    println(io,"model = ",repr(e.model))
    println(io,"labware = ",repr(String(e.labware.name)))
    for (direction,use) in (("aspirate",e.aspirate),("dispense",e.dispense))
        ismissing(use) && continue
        println(io,"\n[",direction,"]")
        println(io,"archetype = ",repr(String(use.archetype)))
        for (k,v) in pairs(use.kwargs)
            v === false || println(io,k," = ",v)
        end
        ismissing(use.height) || println(io,"height = ",repr(string(use.height)))
    end
    println(io,"\n[source]")
    s = e.source
    if s isa CHESSCore.EstimateSource
        println(io,"kind = \"estimate\"\norigin = ",repr(s.origin))
    elseif s isa CHESSCore.DocumentSource
        println(io,"kind = \"document\"\ndocument = ",repr(s.document),"\nrevision = ",repr(s.revision))
    else
        println(io,"kind = \"measured\"\nby = ",repr(s.by),"\ndate = ",s.date)
    end
    String(take!(io))
end

## Building a configuration

# the open slots of the fixture installed in `slot`, or the instrument slot itself
function position_cells(c::CHESSCore.InstrumentConfiguration,p::DeckPositionSpec)
    instrument_slots = Dict(s.name => s for s in c.instrument.slots)
    installed = Dict(i.slot => i for i in c.installed)
    cells = CHESSCore.Slot[]
    for name in p.slots
        haskey(instrument_slots,name) ||
            throw(ArgumentError("position \"$(p.name)\" names slot \"$name\", which instrument \"$(c.instrument.name)\" does not have; slots: $(join(sort!(collect(keys(instrument_slots))),", "))"))
        fixture = get(installed,name,nothing)
        open_slots = isnothing(fixture) || !(fixture.product isa CHESSCore.LabwareProduct) ? CHESSCore.Slot[] :
            CHESSCore.Slot[s for s in fixture.product.slots if !s.fused]
        if isempty(open_slots)
            slot = instrument_slots[name]
            # a stack takes one plate per place, so it counts as as many cells as its capacity
            append!(cells,fill(slot,slot.form isa CHESSCore.Stack ? slot.form.capacity : 1))
        else
            length(p.slots) == 1 || throw(ArgumentError("position \"$(p.name)\" covers several slots, but slot \"$name\" holds the fixture \"$(fixture.product.name)\" with slots of its own"))
            append!(cells,open_slots)
        end
    end
    cells
end

# (rows, columns) of cells named like wells (A1, B3); a column of cells otherwise
function cell_grid(names::Vector{String})
    parsed = [match(r"^([A-Z]+)(\d+)$",n) for n in names]
    n = length(names)
    all(!isnothing,parsed) || return (n,1)
    rows = maximum(well_to_cartesian(m.match)[1] for m in parsed)
    cols = maximum(well_to_cartesian(m.match)[2] for m in parsed)
    rows*cols == n ? (rows,cols) : (n,1)
end

# the products a slot admits, by name
const admitted_cache = IdDict{CHESSCore.Slot,Set{Symbol}}()
function admitted(slot::CHESSCore.Slot)
    get!(admitted_cache,slot) do
        # products without a declared shape would warn for every slot; the declared rule decides
        CHESSCore.without_geometry_warnings() do
            Set{Symbol}(Symbol(p.name) for p in CHESSCore.entries(CHESSCore.LabwareProduct)
                if any(r -> CHESSCore.fit(slot,CHESSCore.Occupant(p),CHESSCore.Placement(rotation=r)).allowed,slot.rotations))
        end
    end
end

# whether the head can aspirate (a source) or dispense (a destination) with `l`, or either when the role is both
function operable(h::Head{I},l::Labware,role::Symbol) where {I<:InstrumentModel}
    rules = mask_rules(I)
    isnothing(rules) && return true
    directions = role == :source ? (:aspirate,) : role == :destination ? (:dispense,) : (:aspirate,:dispense)
    any(d -> !isnothing(resolve_rule(rules,h,l,d)),directions)
end

function deck_position(c::CHESSCore.InstrumentConfiguration,p::DeckPositionSpec,h::Head)
    asp, disp = p.role in (:source,:both), p.role in (:destination,:both)
    p.kind == :empty && return EmptyPosition(p.name)
    p.kind == :unconstrained && return UnconstrainedPosition(p.name,asp,disp,p.shape)
    cells = position_cells(c,p)
    kinds = reduce(intersect,admitted.(cells))
    filter!(k -> operable(h,CHESSCore.build_location(CHESSCore.lookup_product(String(k)),"probe"),p.role),kinds)
    stacked = length(cells) > 1 && all(c -> c === cells[1] && c.form isa CHESSCore.Stack,cells)
    grid = coalesce(p.grid,stacked ? (1,length(cells)) : cell_grid([s.name for s in cells]))
    prod(grid) == length(cells) ||
        throw(ArgumentError("position \"$(p.name)\" has a $(grid[1]) × $(grid[2]) grid but covers $(length(cells)) slots"))
    ConstrainedPosition(p.name,kinds,grid,asp,disp,p.shape)
end

"""
    apply_preferences!(model::Type{<:InstrumentModel}, settings::InstrumentSettings)

Replace entries of `settings` with the values persisted on this machine, for models whose settings can be
persisted (see [`set_cobra_path!`](@ref)). The default does nothing.
"""
apply_preferences!(::Type{<:InstrumentModel},settings::InstrumentSettings) = settings

"""
    Configuration(settings::PourfectoSettings)

The [`Configuration`](@ref) the run settings describe: the deck from the slots of the CHESS instrument product of
their [`PourfectoDeck`](@ref) (and the fixtures installed in them), the head from the [`LiquidHandling`](@ref) facet of
the head the configuration mounts (turned by its mount rotation), the reserved fixtures, the settings of the entry
and its plate names. A deck position admits the labware its slots hold that the head can operate, see
[`LabwareEntry`](@ref).
"""
function Configuration(s::PourfectoSettings)
    d = s.deck
    c = d.configuration
    product = only(CHESSCore.heads(c))
    mounted = [i for i in c.installed if i.product isa CHESSCore.HeadProduct]
    rotation = isempty(mounted) ? 0 : only(mounted).placement.rotation
    head = Head(product,rotation)
    I = get_config_type(head)
    deck = Matrix{DeckPosition}(undef,d.deck_size...)
    for p in d.positions
        deck[p.cell...] = deck_position(c,p,head)
    end
    positions = Dict(p.name => p for p in deck)
    reserved = Reserved[Reserved(build_location(CHESSCore.lookup_product(r.labware),r.name),positions[r.position],r.slot,r.waste) for r in d.reserved]
    for r in reserved
        1 <= r.slot <= prod(slots(r.position)) ||
            throw(ArgumentError("reserved fixture \"$(CHESSCore.name(r.labware))\" is in slot $(r.slot) of \"$(r.position.name)\", which has $(prod(slots(r.position))) slots"))
    end
    settings = apply_preferences!(I,InstrumentSettings(s.settings))
    ismissing(s.plate_names) || (settings["plate_names"] = Dict{String,Any}(s.plate_names.names))
    Configuration{I}(head,deck,settings;instrument = d.tracked ? c.instrument : nothing,reserved)
end

get_config_type(::Head{I}) where {I} = I

"""
    plate_name(config::Configuration, labware::Labware) -> String

The name instrument files give the kind of `labware` on `config`'s instrument, from the `plate_names` of its
settings entry. Throws `ArgumentError` if the entry names none.
"""
function plate_name(config::Configuration,l::Labware)
    names = get(settings(config),"plate_names",Dict{String,Any}())
    k = String(kindname(l))
    haskey(names,k) || throw(ArgumentError("the settings of $(CHESSCore.name(config)) give no plate name for \"$k\"; name a plate_names entry that has it in the pourfecto_settings entry"))
    names[k]
end

const pourfecto_registries = (LabwareEntry,PlateNames,PourfectoDeck,PourfectoSettings)

# Register a Configuration for every run settings entry that has none yet. Returns the names registered.
function register_new_configurations!()
    empty!(entry_rule_cache)
    added = String[]
    for s in CHESSCore.entries(PourfectoSettings)
        haskey(configurations,s.name) && continue
        register_instrument!(Configuration(s);name=s.name)
        push!(added,s.name)
    end
    added
end

"""
    register_lab_configurations!()

Register a [`Configuration`](@ref) in [`configurations`](@ref) for every [`PourfectoSettings`](@ref) entry of the
libraries loaded so far, loading the entries first. Pourfecto uses whatever libraries the session loaded: it
registers the configurations of the libraries loaded before it when it loads, and those of a library loaded
after it as soon as that library is registered, so this function is only needed to register entries added by
hand. Entries already registered are left as they are. Returns the names registered.
"""
function register_lab_configurations!()
    for E in pourfecto_registries
        CHESSCore.load_registered_libraries(E)
    end
    register_new_configurations!()
end

function __init__()
    for E in pourfecto_registries
        CHESSCore.define_registry!(E)
    end
    CHESSCore.register_facet!(:heads,:liquid_handling,LiquidHandling;lazy=true)
    CHESSCore.on_lab_registered(_ -> register_new_configurations!())
    register_lab_configurations!()
end
