## Lab data: the liquid-handling facet of head products and the Pourfecto settings of a lab

const actuator_choices = (continuous = ContinuousActuator, discrete = DiscreteActuator)
const repeater_choices = (single = SingleRepeater, multi = MultiRepeater)

"""
    PistonGroup(count, actuator, repeater, aspirate, dispense, dead_pad)

`count` identical pistons of a head: their `actuator` (`:continuous` or `:discrete`), `repeater` style
(`:single` or `:multi`), the `(minimum, maximum)` volumes they aspirate and dispense and the `dead_pad`
factor. Part of [`LiquidHandling`](@ref).
"""
struct PistonGroup
    count::Int
    actuator::Symbol
    repeater::Symbol
    aspirate::Tuple{Unitful.Volume,Unitful.Volume}
    dispense::Tuple{Unitful.Volume,Unitful.Volume}
    dead_pad::Float64
end

"""
    ChannelBank(shape, capacity, connects, pitch=missing)

The channels of a head in one direction: an array of `shape` (one or two sizes, as the head hangs at
rotation 0) of identical channels of `capacity`. `connects` says which pistons reach which channels:
`:all` (every piston reaches every channel) or `:identity` (piston `i` reaches channel `i`). `pitch` is the
distance between neighbouring channels, in both directions of a two-dimensional array; it is `missing` when it
is not recorded, and a bank of one channel has none. The labware rules that follow from geometry need it, see
[`LabwareAllowance`](@ref).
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
    PistonGroup(count,actuator,repeater,(limits[1],limits[2]),(limits[3],limits[4]),dead_pad)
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
        append!(pistons,fill(Piston{A,R}(g.aspirate,g.dispense,g.dead_pad),g.count))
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

A deck layout: the CHESS [`InstrumentConfiguration`](@ref) it names (whose instrument product gives the deck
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

## Labware allowances

"""
    AllowanceRule(labware, directions, archetype, kwargs)

One rule of a [`LabwareAllowance`](@ref). `labware` is `:grid` (every labware whose wells form a grid that the head
can reach, found from geometry), `:all` (every labware) or a `Set` of product names. `directions` are `:aspirate`
and `:dispense`, `archetype` is `:sliding_window` or `:blanket` and `kwargs` the keyword arguments of the mask.
"""
struct AllowanceRule
    labware::Union{Symbol,Set{Symbol}}
    directions::Vector{Symbol}
    archetype::Symbol
    kwargs::NamedTuple
end

"""
    LabwareAllowance

The labware an instrument model can aspirate from and dispense into, as rules. A rule either names labware, an
override that allows it whatever its recorded dimensions, or says `labware = "grid"`, which allows every labware
whose wells form a grid that the channels of the head can reach: a head of one channel reaches any well grid, and a
head of several channels with a `pitch` reaches a grid whose well pitch divides that pitch (a 9 mm head reaches
every well of a 96-well plate and every other well and row of a 384-well plate). The spacing of the channels in
well units follows from the two pitches. Labware with a single well has no grid and is allowed only by name.

Fields: `name`, `description`, `model`, `rules`. The model is the name of an [`InstrumentModel`](@ref) subtype.
A library can add rules for a model in an entry of its own; the rules of all loaded entries for a model add up.
Rules that name labware win over rules by geometry, and among rules of the same kind the later one wins.

Data file (`labware_allowances/Cobra.toml`):

```toml
description = "Plates of the Cobra"
model = "Cobra"

[[rule]]
labware = "grid"
directions = ["aspirate"]

[[rule]]
labware = "grid"
directions = ["dispense"]
v_out = true          # the channels may hang over the edge of the plate vertically

[[rule]]
labware = ["DeepReservoir"]
directions = ["aspirate", "dispense"]
archetype = "blanket"  # every channel may reach the one well
```

`v_spacing`, `h_spacing`, `v_out` and `h_out` are the keywords of [`sliding_window_mask`](@ref). A rule by geometry
sets the spacing itself.
"""
struct LabwareAllowance <: CHESSCore.RegistryEntry
    name::String
    description::String
    model::String
    rules::Vector{AllowanceRule}
end

CHESSCore.registry_name(::Type{LabwareAllowance}) = :labware_allowances

function _read_flag(t::CHESSCore.Fields,key::AbstractString)
    v = CHESSCore._take(t,key)
    v === missing && return missing
    v isa Bool || CHESSCore.fail(t,key,"must be true or false, got $(repr(v))")
    v
end

function _read_allowance_rule(t::CHESSCore.Fields)
    v = CHESSCore._take(t,"labware")
    labware = if v isa AbstractString && v in ("grid","all")
        Symbol(v)
    elseif v isa AbstractVector && !isempty(v) && all(x -> x isa AbstractString && !isempty(strip(x)),v)
        for n in v
            try
                CHESSCore.lookup_entry(CHESSCore.LabwareProduct,String(n))
            catch e
                e isa CHESSCore.UnknownEntryError || rethrow()
                CHESSCore.fail(t,"labware",sprint(showerror,e))
            end
        end
        Set(Symbol.(v))
    else
        CHESSCore.fail(t,"labware","must be \"grid\", \"all\" or an array of labware product names, got $(repr(v))")
    end
    directions = Symbol.(CHESSCore.read_strings(t,"directions";required=true))
    all(d -> d in (:aspirate,:dispense),directions) || CHESSCore.fail(t,"directions","must be \"aspirate\", \"dispense\" or both")
    allunique(directions) || CHESSCore.fail(t,"directions","lists a direction twice")
    archetype = coalesce(CHESSCore.read_choice(t,"archetype",(:sliding_window,:blanket)),:sliding_window)
    kwargs = (;)
    for key in ("v_spacing","h_spacing")
        n = CHESSCore.read_integer(t,key;default=0)
        n == 0 && continue
        n >= 1 || CHESSCore.fail(t,key,"must be at least 1")
        labware isa Set || CHESSCore.fail(t,key,"is set by geometry for labware = \"$labware\"; name the labware to set it")
        kwargs = merge(kwargs,NamedTuple{(Symbol(key),)}((n,)))
    end
    for key in ("v_out","h_out")
        f = _read_flag(t,key)
        ismissing(f) || (kwargs = merge(kwargs,NamedTuple{(Symbol(key),)}((f,))))
    end
    AllowanceRule(labware,directions,archetype,kwargs)
end

function CHESSCore.parse_entry(::Type{LabwareAllowance},name::String,r::CHESSCore.Fields)
    description = CHESSCore.read_string(r,"description")
    model = CHESSCore.read_string(r,"model")
    haskey(INSTRUMENT_TYPES,model) ||
        CHESSCore.fail(r,"model","\"$model\" is not an instrument model; models: $(join(sort!(collect(keys(INSTRUMENT_TYPES))),", "))")
    rules = AllowanceRule[_read_allowance_rule(t) for t in CHESSCore.read_tables(r,"rule";required=true)]
    LabwareAllowance(name,description,model,rules)
end

# The rule tables of the loaded allowances, by model name. Cleared whenever a library is loaded.
const allowance_cache = Dict{String,Union{Nothing,Vector{MaskRule}}}()

"""
    allowance_rules(model::AbstractString) -> Union{Vector{MaskRule},Nothing}

The [`MaskRule`](@ref)s of every loaded [`LabwareAllowance`](@ref) for the instrument model called `model`, or
`nothing` when none is loaded.
"""
function allowance_rules(model::AbstractString)
    get!(allowance_cache,String(model)) do
        allowances = sort!([a for a in CHESSCore.entries(LabwareAllowance) if a.model == model];by = a -> a.name)
        isempty(allowances) && return nothing
        rules = MaskRule[]
        for a in allowances, r in a.rules, d in r.directions
            push!(rules,MaskRule(r.labware,d,r.archetype,r.kwargs))
        end
        rules
    end
end

mask_rules(::Type{I}) where {I<:InstrumentModel} = allowance_rules(string(nameof(I)))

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
            push!(cells,instrument_slots[name])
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
    grid = coalesce(p.grid,cell_grid([s.name for s in cells]))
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
[`LabwareAllowance`](@ref).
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

const pourfecto_registries = (LabwareAllowance,PlateNames,PourfectoDeck,PourfectoSettings)

# Register a Configuration for every run settings entry that has none yet. Returns the names registered.
function register_new_configurations!()
    empty!(allowance_cache)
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
