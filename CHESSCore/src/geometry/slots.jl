"""
    SlotForm

How a slot takes occupants: [`Single`](@ref) (one occupant), [`CellGrid`](@ref) (occupants cover cells of a
grid) or [`Stack`](@ref) (an ordered pile reached from its ends).
"""
abstract type SlotForm end

"""
    Single()

A slot with one position and one occupant.
"""
struct Single <: SlotForm end

"""
    CellGrid(rows, cols, pitch_x, pitch_y)

A slot made of `rows` × `cols` cells, `pitch_x` apart along the columns and `pitch_y` along the rows. An
occupant covers the cells of its own grid shape (a tube one cell, a strip of eight a column of eight), so
fractional occupancy is derived from the cells covered. `pitch` may be given once for both directions.
A pitch that is not known is `missing`: the fit checks that need it report unknown geometry and the
declared rule decides.
"""
struct CellGrid <: SlotForm
    rows::Int
    cols::Int
    pitch_x::Union{Missing,Float64}
    pitch_y::Union{Missing,Float64}
    function CellGrid(rows::Integer,cols::Integer,pitch_x::Union{Missing,Float64},pitch_y::Union{Missing,Float64})
        rows >= 1 && cols >= 1 || throw(ArgumentError("a cell grid needs at least one row and one column, got $rows × $cols"))
        new(rows,cols,ismissing(pitch_x) ? missing : _positive("pitch_x",pitch_x),ismissing(pitch_y) ? missing : _positive("pitch_y",pitch_y))
    end
end
_mm_or_missing(x) = ismissing(x) ? missing : _mm(x)
CellGrid(rows::Integer,cols::Integer,pitch_x::Unitful.Length,pitch_y::Union{Missing,Unitful.Length}) = CellGrid(rows,cols,_mm(pitch_x),_mm_or_missing(pitch_y))
CellGrid(rows::Integer,cols::Integer,pitch_x::Missing,pitch_y::Unitful.Length) = CellGrid(rows,cols,missing,_mm(pitch_y))
CellGrid(rows::Integer,cols::Integer,pitch::Missing) = CellGrid(rows,cols,missing,missing)
CellGrid(rows::Integer,cols::Integer,pitch::Unitful.Length) = CellGrid(rows,cols,pitch,pitch)

"""
    Stack(capacity; ends=(:top, :bottom))

An ordered pile of at most `capacity` occupants, reached only at the `ends` it lists (`:top`, `:bottom`).
Placing into or taking from the middle is an error.
"""
struct Stack <: SlotForm
    capacity::Int
    ends::Vector{Symbol}
    function Stack(capacity::Integer,ends)
        capacity >= 1 || throw(ArgumentError("a stack needs a capacity of at least 1, got $capacity"))
        e = Symbol.(collect(ends))
        !isempty(e) && all(x -> x in (:top,:bottom),e) && allunique(e) || throw(ArgumentError("stack ends must be :top and/or :bottom, got $(repr(e))"))
        new(capacity,e)
    end
end
Stack(capacity::Integer;ends=(:top,:bottom)) = Stack(capacity,ends)

"""
    Slot(name, centre, form; envelope=missing, fused=false, accepts=String[], rotations=[0])

A position in a labware body or instrument deck. `centre` is `(x, y)` in the body's coordinates: the
corner of the body at A1 is the origin, x runs along the columns and y along the rows (so the centre of
A1 of a microplate is about `(14.38mm, 11.24mm)`). For a cell grid the centre is the centre of the whole
grid. A centre that is not known is `missing`. `form` is a [`SlotForm`](@ref).

`envelope` is the [`Shape`](@ref) an occupant has to fit inside (a pocket, a bore, a well opening), seen
from the slot's floor; `missing` when unknown. A `fused` slot holds a well built with the labware, takes
no occupant and accepts no interfaces; its envelope is the well shape. An open slot lists in `accepts` the
names of the [`HoldingInterface`](@ref)s it grips; every name must be registered. `rotations` are the
turns in degrees an occupant may be placed at, by default none.
"""
struct Slot
    name::String
    centre::Union{Missing,NTuple{2,Float64}}
    form::SlotForm
    envelope::Union{Missing,Shape}
    fused::Bool
    accepts::Vector{String}
    rotations::Vector{Int}
    function Slot(name::AbstractString,centre::Union{Missing,NTuple{2,Float64}},form::SlotForm,envelope,fused::Bool,accepts,rotations)
        isempty(strip(name)) && throw(ArgumentError("a slot needs a name"))
        acc = String.(collect(accepts))
        rot = sort!(unique(Int.(collect(rotations))))
        isempty(rot) && throw(ArgumentError("slot \"$name\" allows no rotation; list at least 0"))
        foreach(_quarter_turns,rot)
        if fused
            isempty(acc) || throw(ArgumentError("fused slot \"$name\" holds a well built with the labware and accepts no interfaces"))
            form isa Single || throw(ArgumentError("fused slot \"$name\" must be a single position, not a $(nameof(typeof(form)))"))
        end
        isempty(acc) || require_interfaces(acc)
        new(String(name),centre,form,envelope,fused,acc,rot)
    end
end
function Slot(name::AbstractString,centre,form::SlotForm=Single();envelope=missing,fused::Bool=false,accepts=String[],rotations=[0])
    Slot(name,ismissing(centre) ? missing : (_mm(centre[1]),_mm(centre[2])),form,envelope,fused,accepts,rotations)
end

"""
    cell_centre(slot, row, col)

The `(x, y)` centre of cell `(row, col)` of a [`CellGrid`](@ref) slot, as Unitful lengths in the body's
coordinates; `missing` when the slot centre or the pitch is unknown.
"""
function cell_centre(s::Slot,row::Integer,col::Integer)
    g = s.form
    g isa CellGrid || throw(ArgumentError("slot \"$(s.name)\" is not a cell grid"))
    1 <= row <= g.rows && 1 <= col <= g.cols || throw(BoundsError(s,(row,col)))
    (ismissing(s.centre) || ismissing(g.pitch_x) || ismissing(g.pitch_y)) && return missing
    ((s.centre[1] + (col-(g.cols+1)/2)*g.pitch_x)*u"mm",(s.centre[2] + (row-(g.rows+1)/2)*g.pitch_y)*u"mm")
end

"""
    slot_centre(slot)

The `(x, y)` centre of `slot` as Unitful lengths, or `missing` when it is unknown.
"""
slot_centre(s::Slot) = ismissing(s.centre) ? missing : (s.centre[1]*u"mm",s.centre[2]*u"mm")

"""
    validate_slots(slots)

Check a slot list: names must be unique. Returns `slots`.
"""
function validate_slots(slots::AbstractVector{Slot})
    seen = Set{String}()
    for s in slots
        s.name in seen && throw(ArgumentError("duplicate slot name \"$(s.name)\""))
        push!(seen,s.name)
    end
    slots
end

"""
    row_letters(row)

The spreadsheet-style letters for a row number: 1 is `"A"`, 26 is `"Z"`, 27 is `"AA"`.
"""
function row_letters(row::Integer)
    row >= 1 || throw(ArgumentError("row must be positive, got $row"))
    out = Char[]
    while row > 0
        row, rem = divrem(row-1,26)
        pushfirst!(out,'A'+rem)
    end
    String(out)
end

"""
    grid(origin, pitch, shape; kwargs...)

The explicit slots of a regular layout: `shape = (rows, cols)` single-position slots whose A1 centre is
`origin = (x, y)` and whose centres are `pitch` apart (one length, or `(pitch_x, pitch_y)`). Slots are
named by row letter and column number and listed column by column (`A1`, `B1`, ..., as the wells of a plate are). The keywords are those of [`Slot`](@ref) and apply
to every slot. An `origin` or `pitch` that is `missing` leaves the centres that depend on it unknown (the
origin slot `A1` is at the origin whatever the pitch).
"""
function grid(origin,pitch,shape::Tuple{Integer,Integer};kwargs...)
    rows, cols = shape
    px, py = pitch isa Tuple ? pitch : (pitch,pitch)
    slots = Slot[]
    for c in 1:cols, r in 1:rows # column by column, like the wells of a plate
        known = !ismissing(origin) && (c == 1 || !ismissing(px)) && (r == 1 || !ismissing(py))
        centre = known ? ((c == 1 ? origin[1] : origin[1]+(c-1)*px),(r == 1 ? origin[2] : origin[2]+(r-1)*py)) : missing
        push!(slots,Slot(row_letters(r)*string(c),centre,Single();kwargs...))
    end
    validate_slots(slots)
end

"""
    ring(centre, radius, count; start_angle=0, kwargs...)

`count` single-position slots evenly spaced on a circle of `radius` around `centre = (x, y)`, as in a
carousel or a tube holder (`missing` for an unknown centre or radius). The first is at `start_angle` degrees measured from the +x axis towards +y;
slots are named `1` to `count`. The keywords are those of [`Slot`](@ref).
"""
function ring(centre,radius,count::Integer;start_angle::Real=0,kwargs...)
    count >= 1 || throw(ArgumentError("a ring needs at least one slot, got $count"))
    known = !ismissing(centre) && !ismissing(radius)
    slots = [Slot(string(i),known ? (centre[1]+radius*cosd(start_angle+360*(i-1)/count),centre[2]+radius*sind(start_angle+360*(i-1)/count)) : missing,Single();kwargs...) for i in 1:count]
    validate_slots(slots)
end

"""
    pile(name, centre, capacity; ends=(:top, :bottom), kwargs...)

A stack slot holding up to `capacity` occupants. The keywords are those of [`Slot`](@ref).
"""
pile(name::AbstractString,centre,capacity::Integer;ends=(:top,:bottom),kwargs...) = Slot(name,centre,Stack(capacity,ends);kwargs...)

"""
    cell_grid(name, centre, shape, pitch; kwargs...)

A cell-grid slot of `shape = (rows, cols)` cells. The keywords are those of [`Slot`](@ref).
"""
function cell_grid(name::AbstractString,centre,shape::Tuple{Integer,Integer},pitch;kwargs...)
    p = pitch isa Tuple ? pitch : (pitch,pitch)
    Slot(name,centre,CellGrid(shape[1],shape[2],p[1],p[2]);kwargs...)
end

"""
    read_slots(fields, key; required=false)

The slot list in the array of tables `[[key]]`, or `missing` when absent and not `required`. Each element
is either one explicit slot or a builder that expands to several. Common keys: `fused` (default false),
`accepts` (interface names), `rotations` (degrees, default `[0]`) and `[key.envelope]` (a shape, see
[`read_shape`](@ref)). Slot lists must have unique names.

A position or pitch that is not known is left out: omit `x` and `y` (both), `pitch_x` and `pitch_y`, a
builder's `origin_x` and `origin_y`, `centre_x` and `centre_y`, or `radius`. The slot then has an unknown
centre or pitch, which fit checks treat as unknown geometry (a warning, and the declared rule decides).

```toml
[[slots]]                     # explicit single slot
name = "pocket"
x = "63.88 mm"
y = "42.74 mm"
accepts = ["SBSFootprint"]
rotations = [0, 180]
[slots.envelope]
kind = "box"
length = "128 mm"
width = "86 mm"
height = "20 mm"

[[slots]]                     # cell grid: form = "cell_grid" with rows, cols, pitch_x, pitch_y
name = "block"
x = "50 mm"
y = "40 mm"
form = "cell_grid"
rows = 8
cols = 4
pitch_x = "9 mm"
pitch_y = "9 mm"
accepts = ["PCRTube"]

[[slots]]                     # stack: form = "stack" (or builder = "pile") with capacity and optional ends
name = "magazine"
x = "0 mm"
y = "0 mm"
form = "stack"
capacity = 12
ends = ["top"]

[[slots]]                     # builder = "grid": origin_x, origin_y, pitch_x, pitch_y, rows, cols
builder = "grid"
origin_x = "14.38 mm"
origin_y = "11.24 mm"
pitch_x = "9 mm"
pitch_y = "9 mm"
rows = 8
cols = 12
fused = true

[[slots]]                     # builder = "ring": centre_x, centre_y, radius, count, optional start_angle
builder = "ring"
centre_x = "100 mm"
centre_y = "100 mm"
radius = "40 mm"
count = 6
```
"""
function read_slots(r::Fields,key::AbstractString;required::Bool=false)
    tables = read_tables(r,key;required)
    tables === missing && return missing
    slots = Slot[]
    for t in tables
        append!(slots,_read_slot_table(t))
    end
    try
        validate_slots(slots)
    catch e
        e isa ArgumentError || rethrow()
        fail(r,key,e.msg)
    end
end

function _read_slot_table(t::Fields)
    builder = read_string(t,"builder";required=false)
    fused = read_bool(t,"fused")
    accepts = _read_interface_names(t)
    rotations = _read_rotations(t)
    envelope = read_shape(t,"envelope")
    common = (; envelope, fused, accepts, rotations)
    mm(k;required=true) = read_quantity(t,k,u"mm";required)
    # a pair of keys that is either given together or left out (unknown)
    function pair(kx,ky)
        x, y = mm(kx;required=false), mm(ky;required=false)
        ismissing(x) == ismissing(y) || fail(t,ismissing(x) ? kx : ky,"give \"$kx\" and \"$ky\" together, or neither when the value is unknown")
        ismissing(x) ? missing : (x,y)
    end
    guard(f) = try f() catch e; e isa ArgumentError ? fail(t,nothing,e.msg) : rethrow() end
    if builder === missing
        name = read_string(t,"name")
        centre = pair("x","y")
        form = read_string(t,"form";required=false)
        form === missing && (form = "single")
        if form == "single"
            guard(() -> [Slot(name,centre,Single();common...)])
        elseif form == "cell_grid"
            rows = read_integer(t,"rows";required=true); cols = read_integer(t,"cols";required=true)
            guard(() -> [Slot(name,centre,CellGrid(rows,cols,mm("pitch_x";required=false),mm("pitch_y";required=false));common...)])
        elseif form == "stack"
            capacity = read_integer(t,"capacity";required=true)
            ends = read_strings(t,"ends")
            guard(() -> [Slot(name,centre,Stack(capacity;ends = isempty(ends) ? (:top,:bottom) : ends);common...)])
        else
            fail(t,"form","unknown slot form \"$form\"; use single, cell_grid or stack")
        end
    elseif builder == "grid"
        origin = pair("origin_x","origin_y")
        pitch = (mm("pitch_x";required=false),mm("pitch_y";required=false))
        rows = read_integer(t,"rows";required=true); cols = read_integer(t,"cols";required=true)
        guard(() -> grid(origin,pitch,(rows,cols);common...))
    elseif builder == "ring"
        centre = pair("centre_x","centre_y")
        radius = mm("radius";required=false); count = read_integer(t,"count";required=true)
        start = read_integer(t,"start_angle";default=0)
        guard(() -> ring(centre,radius,count;start_angle = start,common...))
    elseif builder == "pile"
        name = read_string(t,"name")
        centre = pair("x","y")
        capacity = read_integer(t,"capacity";required=true)
        ends = read_strings(t,"ends")
        guard(() -> [pile(name,centre,capacity;ends = isempty(ends) ? (:top,:bottom) : ends,common...)])
    else
        fail(t,"builder","unknown slot builder \"$builder\"; use grid, ring or pile")
    end
end

function _read_interface_names(t::Fields)
    names = read_strings(t,"accepts")
    for n in names
        try
            lookup_entry(HoldingInterface,n)
        catch e
            e isa UnknownEntryError || rethrow()
            fail(t,"accepts",sprint(showerror,e))
        end
    end
    names
end

function _read_rotations(t::Fields)
    v = _take(t,"rotations")
    v === missing && return [0]
    (v isa AbstractVector && !isempty(v) && all(x -> x isa Integer && x % 90 == 0,v)) ||
        fail(t,"rotations","must be a non-empty array of multiples of 90 (degrees), got $(repr(v))")
    Int.(v)
end
