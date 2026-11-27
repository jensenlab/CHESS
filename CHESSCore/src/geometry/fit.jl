"""
    Occupant(; shape=missing, interfaces=String[], rows=1, cols=1, pitch=missing)

What a slot sees of something placed in it: its outer `shape`, the names of the holding interfaces it
presents, and its own grid of `rows` × `cols` wells or positions with the well `pitch` (one length, or
`(pitch_x, pitch_y)`). A tube is the default 1 × 1; a strip of eight tubes is 8 × 1; a 96-well plate is
8 × 12. A shape or pitch that is not known is `missing`, and fit checks that need it return `missing`.
Interface names must be registered.
"""
struct Occupant
    shape::Union{Missing,Shape}
    interfaces::Vector{String}
    rows::Int
    cols::Int
    pitch_x::Union{Missing,Float64}
    pitch_y::Union{Missing,Float64}
    function Occupant(shape,interfaces,rows::Integer,cols::Integer,pitch_x,pitch_y)
        rows >= 1 && cols >= 1 || throw(ArgumentError("an occupant grid needs at least one row and one column, got $rows × $cols"))
        names = String.(collect(interfaces))
        isempty(names) || require_interfaces(names)
        new(shape,names,rows,cols,pitch_x,pitch_y)
    end
end
function Occupant(;shape=missing,interfaces=String[],rows::Integer=1,cols::Integer=1,pitch=missing)
    px, py = pitch isa Tuple ? pitch : (pitch,pitch)
    Occupant(shape,interfaces,rows,cols,ismissing(px) ? missing : _mm(px),ismissing(py) ? missing : _mm(py))
end

"""
    Placement(; anchor=(1, 1), rotation=0, stack_end=:top)

Where and how an occupant sits in a slot. `anchor` is the `(row, col)` of the cell under the occupant's
own A1 (cell-grid slots), `rotation` is the turn in degrees clockwise seen from above (a multiple of 90),
and `stack_end` is `:top` or `:bottom` (stack slots). A stack is reached only at an end, so any other
`stack_end` is an error.
"""
struct Placement
    anchor::Tuple{Int,Int}
    rotation::Int
    stack_end::Symbol
    function Placement(anchor::Tuple{Int,Int},rotation::Int,stack_end::Symbol)
        stack_end in (:top,:bottom) || throw(ArgumentError("a stack is reached at :top or :bottom only, not at $(repr(stack_end)); placing into the middle of a stack is not possible"))
        _quarter_turns(rotation)
        new(anchor,mod(rotation,360),stack_end)
    end
end
Placement(;anchor=(1,1),rotation::Integer=0,stack_end::Symbol=:top) = Placement((Int(anchor[1]),Int(anchor[2])),Int(rotation),stack_end)

"""
    Fit

The result of [`fit`](@ref). `allowed` is the verdict. `holds` is the declared rule, `clears` the geometric
rule (`missing` when the geometry is unknown), `pitch` the cell pitch match (`missing` when unknown, `true`
when no match is needed), and `cells` the cells covered in a cell grid. `reasons` lists what failed.
"""
struct Fit
    allowed::Bool
    holds::Bool
    clears::Union{Bool,Missing}
    pitch::Union{Bool,Missing}
    cells::Vector{Tuple{Int,Int}}
    reasons::Vector{String}
end

"""
    holds(slot, occupant)

Whether the slot's declared rule admits the occupant: some interface the occupant presents is one the
slot accepts. Geometry alone is never enough, and a fused slot accepts nothing.
"""
holds(s::Slot,o::Occupant) = any(i -> i in s.accepts,o.interfaces)

# true while `without_geometry_warnings` is running its function
const _geometry_warnings_off = Base.ScopedValues.ScopedValue(false)

"""
    without_geometry_warnings(f)

Call `f()` with the "Unknown geometry" warnings of [`fit`](@ref), [`clears`](@ref) and
[`pitch_matches`](@ref) turned off. The verdicts are unchanged. Library loading and deck derivation use it,
since many products have no shape yet; an explicit fit check outside it warns.
"""
without_geometry_warnings(f) = Base.ScopedValues.with(f,_geometry_warnings_off => true)

function _warn_unknown(slot::Slot,what::AbstractString)
    _geometry_warnings_off[] && return nothing
    @warn "Unknown geometry: $what for slot \"$(slot.name)\"; the declared rule decides" maxlog=100
end

const _tol = 1e-6

# true when an outline fits inside another, false when it does not
_fits(f::Rect,e::Rect) = f.x <= e.x+_tol && f.y <= e.y+_tol
_fits(f::Disc,e::Disc) = f.diameter <= e.diameter+_tol
_fits(f::Disc,e::Rect) = f.diameter <= min(e.x,e.y)+_tol
_fits(f::Rect,e::Disc) = hypot(f.x,f.y) <= e.diameter+_tol

function _cells_dims(slot::Slot,o::Occupant,rotation::Int)
    isodd(_quarter_turns(rotation)) ? (o.cols,o.rows) : (o.rows,o.cols)
end

"""
    clears(slot, occupant, placement=Placement())

Whether the occupant's geometry fits the slot: its outline, turned by `placement.rotation`, inside the
slot's envelope, its height within the envelope height, and, in a cell grid, its outline within the cells
it covers. Returns `true`, `false`, or `missing` (with a warning) when the geometry needed is unknown and
no known check failed.
"""
function clears(s::Slot,o::Occupant,p::Placement=Placement())
    results = Union{Bool,Missing}[]
    if ismissing(o.shape)
        _warn_unknown(s,"the occupant has no shape")
        return missing
    end
    out = footprint(o.shape;rotation=p.rotation)
    if ismissing(s.envelope)
        _warn_unknown(s,"the slot has no envelope")
        push!(results,missing)
    else
        push!(results,_fits(out,footprint(s.envelope)))
        push!(results,_mm(shape_height(o.shape)) <= _mm(shape_height(s.envelope))+_tol)
    end
    if s.form isa CellGrid
        g = s.form
        r, c = _cells_dims(s,o,p.rotation)
        if ismissing(g.pitch_x) || ismissing(g.pitch_y)
            _warn_unknown(s,"the cell pitch of the slot")
            push!(results,missing)
        else
            push!(results,_fits(out,Rect(c*g.pitch_x,r*g.pitch_y)))
        end
    end
    any(x -> x === false,results) ? false : any(ismissing,results) ? missing : true
end

"""
    cells_covered(slot, occupant, placement)

The `(row, col)` cells of a [`CellGrid`](@ref) slot the occupant covers: its own grid, turned by the
placement rotation, with its A1 on the anchor cell. The cells may lie outside the grid; [`fit`](@ref)
checks that.

Turned clockwise by a quarter turn, the occupant's A1 moves from the top-left to the top-right of its
footprint, so for an occupant of `rows` × `cols` the cell `(i, j)` of the occupant lies at offset
`(i-1, j-1)`, `(j-1, 1-i)`, `(1-i, 1-j)` or `(1-j, i-1)` from the anchor at rotation 0, 90, 180 or 270.
"""
function cells_covered(s::Slot,o::Occupant,p::Placement)
    s.form isa CellGrid || throw(ArgumentError("slot \"$(s.name)\" is not a cell grid"))
    q = _quarter_turns(p.rotation)
    offset(i,j) = q == 0 ? (i-1,j-1) : q == 1 ? (j-1,1-i) : q == 2 ? (1-i,1-j) : (1-j,i-1)
    [(p.anchor[1]+offset(i,j)[1],p.anchor[2]+offset(i,j)[2]) for i in 1:o.rows for j in 1:o.cols]
end

"""
    pitch_matches(slot, occupant)

Whether the occupant's well pitch equals the cell pitch of a [`CellGrid`](@ref) slot (within 0.1 mm). An
occupant of one cell has no pitch to match and gives `true`. Returns `missing`, with a warning, when the
occupant covers several cells and its pitch or the slot's cell pitch is unknown.
"""
function pitch_matches(s::Slot,o::Occupant)
    g = s.form
    g isa CellGrid || throw(ArgumentError("slot \"$(s.name)\" is not a cell grid"))
    needx, needy = o.cols > 1, o.rows > 1
    if (needx && ismissing(o.pitch_x)) || (needy && ismissing(o.pitch_y))
        _warn_unknown(s,"the occupant's well pitch")
        return missing
    end
    if (needx && ismissing(g.pitch_x)) || (needy && ismissing(g.pitch_y))
        _warn_unknown(s,"the cell pitch of the slot")
        return missing
    end
    (!needx || abs(o.pitch_x-g.pitch_x) <= 0.1) && (!needy || abs(o.pitch_y-g.pitch_y) <= 0.1)
end

"""
    fit(slot, occupant, placement=Placement(); occupied=Set(), count=0)

Whether `occupant` may be placed in `slot` at `placement`. All of these must hold:

- the slot is open and [`holds`](@ref) the occupant (declared interface match);
- the rotation is one the slot allows (by default none);
- the occupant [`clears`](@ref) the slot geometry, using the rotated outline;
- in a [`CellGrid`](@ref): the covered cells lie inside the grid and none is in `occupied` (a set of
  `(row, col)`), and the pitch matches ([`pitch_matches`](@ref));
- in a [`Stack`](@ref): `count` occupants are already there, fewer than the capacity, and
  `placement.stack_end` is an end the stack is reached at.

Geometry that is not known gives `missing` for that rule, with a warning, and the declared rules decide.
The returned [`Fit`](@ref) says which rule failed.
"""
function fit(s::Slot,o::Occupant,p::Placement=Placement();occupied=Set{Tuple{Int,Int}}(),count::Integer=0)
    reasons = String[]
    s.fused && push!(reasons,"slot \"$(s.name)\" is fused: it holds a well built with the labware and takes no occupant")
    h = holds(s,o)
    h || s.fused || push!(reasons,"slot \"$(s.name)\" accepts $(isempty(s.accepts) ? "no interface" : join(s.accepts,", ")), the occupant presents $(isempty(o.interfaces) ? "none" : join(o.interfaces,", "))")
    p.rotation in s.rotations || push!(reasons,"slot \"$(s.name)\" does not allow rotation $(p.rotation)° (allowed: $(join(s.rotations,", ")))")
    cells = Tuple{Int,Int}[]
    pitch = true
    if s.form isa CellGrid
        g = s.form
        cells = cells_covered(s,o,p)
        all(c -> 1 <= c[1] <= g.rows && 1 <= c[2] <= g.cols,cells) || push!(reasons,"the occupant's cells extend outside the $(g.rows) × $(g.cols) grid of slot \"$(s.name)\"")
        taken = filter(c -> c in occupied,cells)
        isempty(taken) || push!(reasons,"cells $(join(taken,", ")) of slot \"$(s.name)\" are already occupied")
        pitch = pitch_matches(s,o)
        pitch === false && push!(reasons,"the occupant's well pitch does not match the cell pitch of slot \"$(s.name)\"")
    elseif s.form isa Stack
        st = s.form
        p.stack_end in st.ends || push!(reasons,"slot \"$(s.name)\" is reached at $(join(st.ends,", ")) only, not at $(p.stack_end)")
        count < st.capacity || push!(reasons,"stack \"$(s.name)\" is full ($(st.capacity) of $(st.capacity))")
    end
    c = clears(s,o,p)
    c === false && push!(reasons,"the occupant does not clear the geometry of slot \"$(s.name)\"")
    Fit(isempty(reasons),h,c,pitch,cells,reasons)
end

"""
    stack_in(slot, order, item, stack_end)

The pile after adding `item` at `stack_end` (`:top` or `:bottom`). `order` is the pile from bottom to top.
Throws `ArgumentError` when the stack is full or not reached at that end.
"""
function stack_in(s::Slot,order::AbstractVector,item,stack_end::Symbol)
    st = _stack(s,stack_end)
    length(order) < st.capacity || throw(ArgumentError("stack \"$(s.name)\" is full ($(st.capacity) of $(st.capacity))"))
    stack_end == :top ? vcat(order,[item]) : vcat([item],order)
end

"""
    stack_out(slot, order, stack_end)

`(item, rest)`: the occupant taken from `stack_end` of the pile `order` (bottom to top) and the pile
left. Throws `ArgumentError` when the stack is empty or not reached at that end.
"""
function stack_out(s::Slot,order::AbstractVector,stack_end::Symbol)
    _stack(s,stack_end)
    isempty(order) && throw(ArgumentError("stack \"$(s.name)\" is empty"))
    stack_end == :top ? (last(order),order[1:end-1]) : (first(order),order[2:end])
end

function _stack(s::Slot,stack_end::Symbol)
    st = s.form
    st isa Stack || throw(ArgumentError("slot \"$(s.name)\" is not a stack"))
    stack_end in st.ends || throw(ArgumentError("stack \"$(s.name)\" is reached at $(join(st.ends,", ")) only, not at $stack_end"))
    st
end

"""
    cell_count(slot)

The number of cells `slot` offers: rows × columns for a cell grid, the capacity for a stack, 1 otherwise.
"""
cell_count(s::Slot) = s.form isa CellGrid ? s.form.rows*s.form.cols : s.form isa Stack ? s.form.capacity : 1

"""
    occupancy(slot, taken)

The fraction of `slot` occupied, as an exact `Rational`: for a cell grid `taken` is the set of occupied
cells, otherwise the number of occupants. A tube in the 32-cell ProFlex block gives `1//32`, a strip of
eight `1//4`.
"""
occupancy(s::Slot,taken::AbstractSet) = length(taken)//cell_count(s)
occupancy(s::Slot,taken::Integer) = taken//cell_count(s)

"""
    occupancy(slots, taken)

The fraction of the cells of the open `slots` that are occupied. `taken` maps a slot name to its occupied
cells or count; a slot missing from it is empty. Fused slots hold wells, not occupants, and do not count.
A list without open slots gives `0//1`.
"""
function occupancy(slots::AbstractVector{Slot},taken::AbstractDict)
    open = filter(s -> !s.fused,slots)
    total = sum(cell_count,open;init=0)
    total == 0 && return 0//1
    used = sum(open;init=0) do s
        t = get(taken,s.name,s.form isa CellGrid ? Set{Tuple{Int,Int}}() : 0)
        t isa AbstractSet ? length(t) : Int(t)
    end
    used//total
end

# Value equality for the immutable description types; `isequal` so a `missing` envelope or shape equals itself.
const _valuetypes = Union{Box,RoundedBox,Cylinder,Frustum,Composite,Single,CellGrid,Stack,Slot,Occupant,Placement}
Base.:(==)(a::T,b::T) where {T<:_valuetypes} = all(f -> isequal(getfield(a,f),getfield(b,f)),fieldnames(T))
Base.hash(a::T,h::UInt) where {T<:_valuetypes} = foldl((h,f) -> hash(getfield(a,f),h),fieldnames(T);init=hash(T,h))
