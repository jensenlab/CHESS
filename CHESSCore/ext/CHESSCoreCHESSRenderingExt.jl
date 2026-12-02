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
const _TUBE_CELL = 34.0              # mm, a cell for one tube or bottle when nothing about its size is known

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
# the SBS footprint, and nothing otherwise. A chamfer at A1 comes from the body when it states one.
function _body_keywords(p)
    b = p.body
    if !ismissing(b)
        d = CHESSCore.dimensions(CHESSCore.bounding_box(b))
        kw = (; width = _mm(d[1]), height = _mm(d[2]))
        b isa CHESSCore.RoundedBox || return kw
        return (; kw..., corner = _mm(b.corner_radius), chamfer = b.a1_chamfer > 0 ? _mm(b.a1_chamfer) : 6.0)
    end
    "SBSFootprint" in p.interfaces && return (; width = CHESSRendering.SBS_FOOTPRINT[1], height = CHESSRendering.SBS_FOOTPRINT[2])
    return (;)
end

"""
    CHESSCore.well_grid(l; kwargs...)

The geometry of `l` for drawing, from its product: the footprint from the body (or the SBS footprint), the well
centres and pitch from the slots, and the well shape from the well specification. What the product does not state
is drawn as a generic plate (see `CHESSRendering.WellGrid`), a grid of tubes or bottles as large round wells, and a
single well of an SBS reservoir as a rectangle that fills its footprint. Keywords override the geometry.
"""
function CHESSCore.well_grid(l::Labware; kwargs...)
    R, C = shape(l)
    R * C >= 1 || throw(ArgumentError("labware \"$(name(l))\" has no wells to draw"))
    p = CHESSCore.product(l)
    body = _body_keywords(p)
    xy = _well_centres(p, R, C)
    pitch = xy === nothing ? missing : _pitch(xy)
    kw = (;)
    if xy !== nothing && pitch !== missing
        dx, dy = pitch
        dx = dx === nothing ? (dy === nothing ? nothing : dy) : dx
        dy = dy === nothing ? dx : dy
        dx === nothing || (kw = (; kw..., pitch = (dx, dy)))
        if haskey(body, :width)     # centres are measured from the A1 corner of a body whose size is known
            kw = (; kw..., x0 = xy[1, 1][1], y0 = xy[1, 1][2])
        elseif dx !== nothing       # otherwise only the spacing is known: the footprint is the wells and a margin
            kw = (; kw..., width = dx * C, height = dy * R)
        end
    end
    kw = (; kw..., body...)
    kw = (; kw..., _well_keywords(ismissing(p.well) ? missing : p.well.shape)...)
    if !haskey(kw, :shape)
        pitch_known = haskey(kw, :pitch) ? minimum(kw.pitch) : nothing
        if R * C == 1
            W, H = haskey(kw, :width) ? (kw.width, kw.height) : (_TUBE_CELL, _TUBE_CELL)
            kw = haskey(kw, :width) ? (; kw..., x0 = W / 2, y0 = H / 2, shape = :rect, well = (W - 16, H - 16), corner_radius = 3.0) :
                                      (; kw..., width = W, height = H, x0 = W / 2, y0 = H / 2, shape = :circle, well = 0.88 * W)
        elseif pitch_known !== nothing && pitch_known >= _ROUND_WELL_MIN_PITCH
            kw = (; kw..., shape = :circle, well = 0.85 * pitch_known)
        end
    end
    return CHESSRendering.WellGrid(R, C; name = name(l), kw..., kwargs...)
end

function CHESSCore.labware_scene(l::Labware; well_heatmap::Bool = false, grid = CHESSCore.well_grid(l), kwargs...)
    if well_heatmap
        quants = map(s -> s isa Empty ? 0.0 : Float64(ustrip(uconvert(u"µL", quantity(s)))), stock.(CHESSCore.wells(l)))
        return CHESSRendering.grid_scene(grid; values = quants, bar_title = "Volume (µL)", kwargs...)
    end
    return CHESSRendering.grid_scene(grid; kwargs...)
end

end # module CHESSCoreCHESSRenderingExt
