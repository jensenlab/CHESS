"""
    CHESSCoreCHESSRenderingExt

Draws a [`CHESSCore.Labware`](@ref) as a `CHESSRendering` scene: a grid of wells with row letters and column
numbers, optionally coloured by each well's stock quantity. Loads only when `CHESSRendering` is also `using`'d;
`CHESSCore`'s base package has no dependency on it.

Downstream packages that decorate a labware picture (`Pourfecto`'s well highlighting, for example) build on
`labware_scene` here rather than redefining it.
"""
module CHESSCoreCHESSRenderingExt

using CHESSCore, CHESSRendering, Unitful

const _ROUND_WELL_MIN_PITCH = 15.0   # mm; a grid this wide holds tubes and bottles, drawn as large round wells

_mm(x::Real) = Float64(x)   # shapes store their dimensions as plain millimetres
_mm(x) = Float64(ustrip(u"mm", x))

# The (x, y) centres of the wells A1 to the last, in the body's coordinates, as a matrix; `nothing` when the product
# lacks a slot for a well or does not know a centre.
function _well_centres(p, R, C)
    by = Dict(s.name => s for s in p.slots)
    out = Matrix{NTuple{2,Float64}}(undef, R, C)
    for r in 1:R, c in 1:C
        s = get(by, CHESSRendering.well_name(r, c), nothing)
        (s === nothing || ismissing(s.centre)) && return nothing
        out[r, c] = s.centre
    end
    return out
end

# The pitch of a regular grid of centres as (dx, dy), `nothing` for a direction with one well, or `missing` when the
# grid is irregular.
function _pitch(xy)
    R, C = size(xy)
    dx = C > 1 ? (xy[1, C][1] - xy[1, 1][1]) / (C - 1) : nothing
    dy = R > 1 ? (xy[R, 1][2] - xy[1, 1][2]) / (R - 1) : nothing
    for r in 1:R, c in 1:C
        (dx === nothing || abs(xy[r, c][1] - (xy[1, 1][1] + dx * (c - 1))) < 0.05) &&
        (dy === nothing || abs(xy[r, c][2] - (xy[1, 1][2] + dy * (r - 1))) < 0.05) || return missing
        (dx === nothing ? abs(xy[r, c][1] - xy[1, 1][1]) < 0.05 : true) || return missing
        (dy === nothing ? abs(xy[r, c][2] - xy[1, 1][2]) < 0.05 : true) || return missing
    end
    return (dx, dy)
end

# The drawing of one well from its shape: keywords for `WellGrid`, empty when the shape is not known.
_well_keywords(::Missing) = (;)
_well_keywords(s::CHESSCore.Cylinder) = (; shape = :circle, well = _mm(s.diameter))
_well_keywords(s::CHESSCore.Frustum) = (; shape = :circle, well = _mm(s.top_diameter))
_well_keywords(s::CHESSCore.Box) = (; shape = :rect, well = (_mm(s.length), _mm(s.width)))
_well_keywords(s::CHESSCore.RoundedBox) = (; shape = :rect, well = (_mm(s.length), _mm(s.width)), corner_radius = _mm(s.corner_radius))
function _well_keywords(s::CHESSCore.Shape)
    d = CHESSCore.dimensions(CHESSCore.bounding_box(s))
    return (; shape = :circle, well = _mm(d[1]))
end

# The footprint and corner of the body: its bounding box when known, the SBS footprint for a product that presents
# the SBS footprint, and nothing otherwise. A chamfer at A1 is drawn only when the body states one.
function _body_keywords(p)
    b = p.body
    if !ismissing(b)
        d = CHESSCore.dimensions(CHESSCore.bounding_box(b))
        kw = (; width = _mm(d[1]), height = _mm(d[2]), chamfer = 0.0)
        b isa CHESSCore.RoundedBox || return kw
        return (; kw..., corner = _mm(b.corner_radius), chamfer = _mm(b.a1_chamfer), bottom_chamfer = _mm(b.bottom_chamfer))
    end
    "SBSFootprint" in p.interfaces && return (; width = CHESSRendering.SBS_FOOTPRINT[1], height = CHESSRendering.SBS_FOOTPRINT[2], chamfer = 0.0)
    return (;)
end

# --- holders: racks, boxes and holders whose slots take other labware ----------------------------------------

const _SBS_INTERFACES = ("SBSFootprint", "NimbusRackFootprint")
const _FREE_MARGIN = 9.0             # mm around the wells of a product with no body and no standard footprint
const _VESSEL_ROUND = 20.0           # mm, drawn width of a tube whose size is not known
const _VESSEL_BOTTLE = 70.0          # mm, drawn width of a bottle whose size is not known
const _TROUGH = (40.0, 90.0)         # mm, drawn size of a reservoir whose size is not known

_isholder(p) = any(s -> !s.fused, p.slots)
_issbs(p) = any(i -> i in _SBS_INTERFACES, p.interfaces)

# The rows and columns of a holder from the names of its slots ("A1", "B3", ...); a single slot or a slot whose
# form is a grid of cells is one position or the rows and columns of the grid.
function _slot_dims(p)
    if length(p.slots) == 1
        f = only(p.slots).form
        return f isa CHESSCore.CellGrid ? (f.rows, f.cols) : (1, 1)
    end
    rc = [match(r"^([A-Z])(\d+)$", s.name) for s in p.slots]
    any(isnothing, rc) && return (length(p.slots), 1)
    return (maximum(Int(only(m[1])) - Int('A') + 1 for m in rc), maximum(parse(Int, m[2]) for m in rc))
end

# The centres of the slots of a holder as a matrix, expanding a slot that is a grid of cells.
function _slot_centres(p, R, C)
    if length(p.slots) == 1 && only(p.slots).form isa CHESSCore.CellGrid && !ismissing(only(p.slots).centre)
        s = only(p.slots)
        px = coalesce(s.form.pitch_x, 9.0)
        py = coalesce(s.form.pitch_y, 9.0)
        return [(s.centre[1] + (c - (C + 1) / 2) * px, s.centre[2] + (r - (R + 1) / 2) * py) for r in 1:R, c in 1:C]
    end
    return _well_centres(p, R, C)
end

# --- single vessels: bottles, tubes, tips and troughs seen from above ------------------------------------------

_capacity_ul(p) = ismissing(p.well) ? NaN : Float64(ustrip(u"µL", p.well.capacity))

# A round vessel of width `d`: wall, liquid and, for a bottle, a ring for the neck; for a tip, a ring for its orifice.
function _round_vessel(d; liquid, marks = Float64[])
    return (; body = :round, width = d, height = d, x0 = d / 2, y0 = d / 2, shape = :circle, well = liquid * d, marks = marks)
end

function _trough(W, H)
    return (; width = W, height = H, x0 = W / 2, y0 = H / 2, chamfer = 0.0, corner = 4.0, shape = :rect,
            well = (W - 10.0, H - 10.0), corner_radius = 3.0)
end

# The drawing of one vessel from its body: a bottle or tube is a circle, a tip a circle with a ring for its orifice
# and a box a rounded rectangle. A vessel with no body is drawn at a generic size, a bottle for a bottle
# seat, a trough for a large volume without any seat, a tube otherwise.
function _vessel_keywords(p)
    b = p.body
    cap = _capacity_ul(p)
    bottle = "BottleSeat" in p.interfaces
    if b isa CHESSCore.Cylinder
        d = _mm(b.diameter)
        return bottle ? _round_vessel(d; liquid = 0.86, marks = [0.42d]) : _round_vessel(d; liquid = 0.74)
    elseif b isa CHESSCore.Frustum
        top, bottom = _mm(b.top_diameter), _mm(b.bottom_diameter)
        d = max(top, bottom)
        return _round_vessel(d; liquid = 0.72, marks = [min(top, bottom)])
    elseif b isa CHESSCore.Box || b isa CHESSCore.RoundedBox
        bb = CHESSCore.dimensions(CHESSCore.bounding_box(b))
        return _trough(_mm(bb[1]), _mm(bb[2]))
    elseif !ismissing(b)
        d = _mm(CHESSCore.dimensions(CHESSCore.bounding_box(b))[1])
        return _round_vessel(d; liquid = 0.74)
    end
    bottle && return _round_vessel(_VESSEL_BOTTLE; liquid = 0.86, marks = [0.42 * _VESSEL_BOTTLE])
    isempty(p.interfaces) && cap >= 5000 && return _trough(_TROUGH...)
    return _round_vessel(_VESSEL_ROUND; liquid = 0.74)
end

"""
    CHESSCore.well_grid(l; kwargs...)

The geometry of `l` for drawing, from its product: the footprint from the body (or the SBS footprint), the well
centres and pitch from the slots, and the well shape from the well specification. What the product does not state
is drawn as a generic plate (see `CHESSRendering.WellGrid`). A single bottle, tube, conical or tip is drawn from
above as a round vessel, a single reservoir with a box body as a rounded rectangle, and a holder (a rack, tube box,
tip rack or plate holder, whose slots take other labware) as its footprint with a dashed outline for each slot.
Keywords override the geometry.
"""
function CHESSCore.well_grid(l::Labware; kwargs...)
    p = CHESSCore.product(l)
    holder = _isholder(p)
    R, C = holder ? _slot_dims(p) : shape(l)
    R * C >= 1 || throw(ArgumentError("labware \"$(name(l))\" has no wells or slots to draw"))
    if !holder && R * C == 1 && !_issbs(p)
        return CHESSRendering.WellGrid(1, 1; name = CHESSRendering.display_name(name(l)), _vessel_keywords(p)..., kwargs...)
    end
    body = _body_keywords(p)
    if !haskey(body, :width) && _issbs(p)
        body = (; width = CHESSRendering.SBS_FOOTPRINT[1], height = CHESSRendering.SBS_FOOTPRINT[2])
    end
    body = (; chamfer = 0.0, body...)   # a corner is cut only where the product states a chamfer
    xy = holder ? _slot_centres(p, R, C) : _well_centres(p, R, C)
    pitch = xy === nothing ? missing : _pitch(xy)
    kw = (;)
    if xy !== nothing && pitch !== missing
        dx, dy = pitch
        dx = dx === nothing ? (dy === nothing ? nothing : dy) : dx
        dy = dy === nothing ? dx : dy
        dx === nothing || (kw = (; kw..., pitch = (dx, dy)))
        if haskey(body, :width)     # centres are measured from the A1 corner of a body whose size is known
            kw = (; kw..., x0 = xy[1, 1][1], y0 = xy[1, 1][2])
        elseif holder && length(p.slots) == 1 && R * C > 1   # a grid of cells centred on a slot: the footprint is the slot's quadrant
            kw = (; kw..., width = 2 * only(p.slots).centre[1], height = 2 * only(p.slots).centre[2],
                  x0 = xy[1, 1][1], y0 = xy[1, 1][2])
        elseif dx !== nothing       # otherwise only the spacing is known: the footprint is the wells and a margin
            kw = (; kw..., width = dx * (C - 1) + 2 * _FREE_MARGIN, height = dy * (R - 1) + 2 * _FREE_MARGIN)
        end
    end
    kw = (; kw..., body...)
    if holder
        W, H = get(kw, :width, CHESSRendering.SBS_FOOTPRINT[1]), get(kw, :height, CHESSRendering.SBS_FOOTPRINT[2])
        if R * C == 1
            kw = (; kw..., width = W, height = H, x0 = W / 2, y0 = H / 2, shape = :rect, well = (W - 8.0, H - 8.0), corner_radius = 3.0)
        else
            m = haskey(kw, :pitch) ? minimum(kw.pitch) : 9.0
            kw = (; kw..., shape = :circle, well = (m >= 15 ? 0.9 : 0.78) * m)
        end
        env = isempty(p.slots) ? missing : first(p.slots).envelope
        socket = env isa CHESSCore.Box || env isa CHESSCore.RoundedBox ? (_mm(env.length), _mm(env.width)) : nothing   # a square pocket for a round tube
        return CHESSRendering.WellGrid(R, C; name = CHESSRendering.display_name(name(l)), kw..., slotted = true, socket = socket, kwargs...)
    end
    kw = (; kw..., _well_keywords(ismissing(p.well) ? missing : p.well.shape)...)
    if !haskey(kw, :shape)
        pitch_known = haskey(kw, :pitch) ? minimum(kw.pitch) : nothing
        if R * C == 1    # one well of an SBS reservoir fills its footprint
            W, H = get(kw, :width, CHESSRendering.SBS_FOOTPRINT[1]), get(kw, :height, CHESSRendering.SBS_FOOTPRINT[2])
            kw = (; kw..., width = W, height = H, x0 = W / 2, y0 = H / 2, shape = :rect, well = (W - 16, H - 16), corner_radius = 3.0)
        elseif pitch_known !== nothing && pitch_known >= _ROUND_WELL_MIN_PITCH
            kw = (; kw..., shape = :circle, well = 0.85 * pitch_known)
        end
    end
    return CHESSRendering.WellGrid(R, C; name = CHESSRendering.display_name(name(l)), kw..., kwargs...)
end

function CHESSCore.labware_scene(l::Labware; well_heatmap::Bool = false, grid = CHESSCore.well_grid(l), kwargs...)
    if well_heatmap
        quants = map(s -> s isa Empty ? 0.0 : Float64(ustrip(uconvert(u"µL", quantity(s)))), stock.(CHESSCore.wells(l)))
        return CHESSRendering.grid_scene(grid; values = quants, bar_title = "Volume (µL)", kwargs...)
    end
    return CHESSRendering.grid_scene(grid; kwargs...)
end

end # module CHESSCoreCHESSRenderingExt
