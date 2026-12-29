"""
    SBS_FOOTPRINT

Footprint of an SBS plate in mm, `(127.76, 85.48)`.
"""
const SBS_FOOTPRINT = (127.76, 85.48)
"""
    SBS_SLOT

The size of a position that holds an SBS plate, in mm: [`SBS_FOOTPRINT`](@ref) plus an even 3 mm margin on every
side.
"""
const SBS_SLOT = (SBS_FOOTPRINT[1] + 6.0, SBS_FOOTPRINT[2] + 6.0)

"""
    Slot(name, x, y, w, h; shape = :rect, accepts = String[], fixture = "", pad, inner = Slot[], label = "")

A named place that holds one item, drawn as a box (`shape = :rect`) or a circle (`:circle`) of `w` by `h` mm
centred on `(x, y)`. An item placed in the slot fills it less `pad` mm on every side (3 for rectangles, 0 for
circles by default). `accepts` lists the kinds of item the slot takes, empty for any. A non-empty `fixture`
marks a slot that is always occupied by the named fixture, such as a waste position or a tip box. `inner`
holds slots nested in this one, with coordinates relative to its centre. `label` is the text drawn for the slot's
name when that should read differently from `name`, which stays the key; it is empty to draw `name`.
"""
struct Slot
    name::String
    x::Float64
    y::Float64
    w::Float64
    h::Float64
    shape::Symbol
    accepts::Vector{String}
    fixture::String
    pad::Float64
    inner::Vector{Slot}
    label::String
end

function Slot(name::AbstractString, x::Real, y::Real, w::Real, h::Real; shape::Symbol = :rect,
              accepts = String[], fixture::AbstractString = "", pad::Real = shape === :circle ? 0.0 : 3.0,
              inner::AbstractVector{Slot} = Slot[], label::AbstractString = "")
    shape in (:rect, :circle) || throw(ArgumentError("slot shape must be :rect or :circle, got :$shape"))
    return Slot(String(name), Float64(x), Float64(y), Float64(w), Float64(h), shape, String.(accepts),
                String(fixture), Float64(pad), collect(inner), String(label))
end

"""
    SlotLayout(name, width, height, slots; front = nothing)

A set of named slots inside a `width` by `height` mm extent. The renderer sees only this: where the slots
are, how big, and what they accept. A deck, a tube rack and an auto-arranged bench all reduce to one.
`front` is `nothing` or the side the operator stands on (`:bottom`, `:top`, `:left`, `:right`).
"""
struct SlotLayout
    name::String
    width::Float64
    height::Float64
    slots::Vector{Slot}
    front::Union{Nothing,Symbol}
end

function SlotLayout(name::AbstractString, width::Real, height::Real, slots::AbstractVector{Slot}; front = nothing)
    front in (nothing, :bottom, :top, :left, :right) || throw(ArgumentError("front must be nothing, :bottom, :top, :left or :right"))
    names = [s.name for s in slots]
    allunique(names) || throw(ArgumentError("slot names in layout \"$name\" are not unique: $(names[findfirst(n -> count(==(n), names) > 1, names)])"))
    return SlotLayout(String(name), Float64(width), Float64(height), collect(slots), front)
end

"""
    find_slot(layout, path) -> (slot, x, y)

The slot at `path` (a tuple or vector of slot names, outermost first) and its centre in layout coordinates.
"""
function find_slot(layout::SlotLayout, path)
    slots, ox, oy, found = layout.slots, 0.0, 0.0, nothing
    for name in path
        i = findfirst(s -> s.name == name, slots)
        i === nothing && throw(KeyError(join(path, "/")))
        found = slots[i]
        ox += found.x
        oy += found.y
        slots = found.inner
    end
    found === nothing && throw(ArgumentError("empty slot path"))
    return found, ox, oy
end

# --- helpers that build slot lists ------------------------------------------------------------------

"""
    sbs_slot(name, x, y; kw...)

A position for one SBS plate centred on `(x, y)`, sized as [`SBS_SLOT`](@ref).
"""
sbs_slot(name, x, y; kw...) = Slot(name, x, y, SBS_SLOT...; kw...)

"""
    grid_slots(rows, cols; x0, y0, dx, dy, w, h, names = nothing, kw...) -> Vector{Slot}

`rows` by `cols` slots of size `w` by `h`, the first centred on `(x0, y0)` with pitch `dx` along columns and
`dy` along rows, in row-major order. Names default to "A1", "A2", ..., row letters first.
"""
function grid_slots(rows::Integer, cols::Integer; x0, y0, dx, dy, w, h, names = nothing, kw...)
    return [Slot(names === nothing ? string(letter_code(r), c) : names[(r - 1) * cols + c],
                 x0 + dx * (c - 1), y0 + dy * (r - 1), w, h; kw...) for r in 1:rows for c in 1:cols]
end

"""
    ring_slots(n; cx, cy, radius, w, h, start = -pi/2, names = string.(1:n), kw...) -> Vector{Slot}

`n` slots evenly spaced on a circle of `radius` mm around `(cx, cy)`, clockwise from angle `start` (straight up
by default). For carousels.
"""
function ring_slots(n::Integer; cx, cy, radius, w, h, start = -pi / 2, names = string.(1:n), kw...)
    return [Slot(names[i], cx + radius * cos(start + 2pi * (i - 1) / n), cy + radius * sin(start + 2pi * (i - 1) / n), w, h; kw...)
            for i in 1:n]
end

"""
    pile_slots(n; x, y, dx = 0, dy = 0, w, h, names = string.(1:n), kw...) -> Vector{Slot}

`n` slots stacked at `(x, y)`, each offset by `(dx, dy)` from the one before. For stackers, where position 1 is
the bottom of the stack.
"""
function pile_slots(n::Integer; x, y, dx = 0.0, dy = 0.0, w, h, names = string.(1:n), kw...)
    return [Slot(names[i], x + dx * (i - 1), y + dy * (i - 1), w, h; kw...) for i in 1:n]
end

"""
    auto_slots(sizes; maxwidth = 280, gap = 8, names = string.(1:n), kw...) -> (slots, width, height)

Slots for items of the given `(w, h)` sizes, placed left to right in order and wrapped onto a new row when a
row would pass `maxwidth` mm. Returns the slots and the extent they occupy, including a margin of `gap` mm all round. For handhelds and benches that
have no fixed positions.
"""
function auto_slots(sizes::AbstractVector; maxwidth = 280.0, gap = 8.0, names = string.(1:length(sizes)), kw...)
    slots = Slot[]
    x, y, rowh, width = gap, gap, 0.0, 0.0
    for (i, (w, h)) in enumerate(sizes)
        if x > gap && x + w > maxwidth
            x, y, rowh = gap, y + rowh + gap, 0.0
        end
        shape = w == h && w < 60 ? :circle : :rect
        push!(slots, Slot(names[i], x + w / 2, y + h / 2, w, h; shape = shape, kw...))
        x += w + gap
        rowh = max(rowh, h)
        width = max(width, x - gap)
    end
    return slots, width + gap, y + rowh + gap
end
