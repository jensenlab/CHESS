# --- moving and combining scenes ----------------------------------------------------------------------

"""
    translate(p::Prim, dx, dy) -> Prim

`p` moved by `(dx, dy)` mm.
"""
translate(p::Box, dx, dy) = Box(p.x + dx, p.y + dy, p.w, p.h, p.r, p.fill, p.stroke, p.sw, p.dash, p.role, p.ref, p.title)
translate(p::Disc, dx, dy) = Disc(p.cx + dx, p.cy + dy, p.r, p.fill, p.stroke, p.sw, p.role, p.ref, p.title)
translate(p::Segment, dx, dy) = Segment(p.x1 + dx, p.y1 + dy, p.x2 + dx, p.y2 + dy, p.stroke, p.sw, p.role, p.ref)
translate(p::Label, dx, dy) = Label(p.x + dx, p.y + dy, p.text, p.fs, p.anchor, p.fill, p.bold, p.role, p.ref)
translate(p::Path, dx, dy) = Path(_shift(p.d, dx, dy), (p.bbox[1] + dx, p.bbox[2] + dy, p.bbox[3] + dx, p.bbox[4] + dy),
                                  p.fill, p.stroke, p.sw, p.role, p.ref)

"""
    arrange(scenes; columns = length(scenes), gap = 6, title = "", theme = :light) -> Scene

Place `scenes` in a grid of `columns` columns, left to right and then top to bottom, with `gap` mm between them
and an optional overall `title`. The background and hatch colours are those of the first scene. A `ref` of
a primitive is prefixed with the scene's position (`"1:"`, `"2:"`, ...) so that references stay unique.
"""
function arrange(scenes::AbstractVector{Scene}; columns::Integer = length(scenes), gap::Real = 6.0,
                 title::AbstractString = "", theme = :light)
    isempty(scenes) && throw(ArgumentError("nothing to arrange"))
    T = scene_theme(theme)
    columns = max(1, min(columns, length(scenes)))
    rows = cld(length(scenes), columns)
    colw = [maximum(scenes[i].width for i in c:columns:length(scenes)) for c in 1:columns]
    rowh = [maximum(scenes[i].height for i in (r - 1) * columns + 1:min(r * columns, length(scenes))) for r in 1:rows]
    top = isempty(title) ? 0.0 : 10.0
    prims = Prim[]
    isempty(title) || push!(prims, Label(_MARGIN, _MARGIN + 4, title; fs = 5.2, fill = T.text, bold = true, role = :title))
    for (i, s) in enumerate(scenes)
        r, c = fldmod1(i, columns)
        dx = sum(colw[1:c - 1]; init = 0.0) + gap * (c - 1)
        dy = top + sum(rowh[1:r - 1]; init = 0.0) + gap * (r - 1)
        for p in s.prims
            q = translate(p, dx, dy)
            push!(prims, _with_ref(q, string(i, ":", p.ref)))
        end
    end
    return Scene(prims, sum(colw) + gap * (columns - 1), top + sum(rowh) + gap * (rows - 1),
                 String(title), scenes[1].background, scenes[1].hatch)
end

_with_ref(p::Box, ref) = Box(p.x, p.y, p.w, p.h, p.r, p.fill, p.stroke, p.sw, p.dash, p.role, ref, p.title)
_with_ref(p::Disc, ref) = Disc(p.cx, p.cy, p.r, p.fill, p.stroke, p.sw, p.role, ref, p.title)
_with_ref(p::Segment, ref) = Segment(p.x1, p.y1, p.x2, p.y2, p.stroke, p.sw, p.role, ref)
_with_ref(p::Label, ref) = Label(p.x, p.y, p.text, p.fs, p.anchor, p.fill, p.bold, p.role, ref)
_with_ref(p::Path, ref) = Path(p.d, p.bbox, p.fill, p.stroke, p.sw, p.role, ref)

"""
    write_svg(path, scene) -> path

Write `scene` to `path` as an SVG file.
"""
function write_svg(path::AbstractString, s::Scene)
    write(path, to_svg(s))
    return path
end

# --- a categorical scatter -----------------------------------------------------------------------------

"""
    scatter_scene(categories, x, y; colors, ytitle = "", title = "", theme = :light) -> Scene

Points `y` against the category `x[i]` (an index into `categories`), one dot per point, in `colors[i]`. The
categories label the horizontal axis and the vertical axis gets round ticks.
"""
function scatter_scene(categories::AbstractVector, x::AbstractVector{<:Integer}, y::AbstractVector{<:Real};
                       colors::AbstractVector = fill("#4292c6", length(x)), ytitle::AbstractString = "",
                       title::AbstractString = "", theme = :light)
    length(x) == length(y) == length(colors) || throw(DimensionMismatch("x, y and colors must have the same length"))
    T = scene_theme(theme)
    pw, ph = 120.0, 70.0
    top = isempty(title) ? 0.0 : 8.0
    ox, oy = _MARGIN + 14.0, _MARGIN + top
    prims = Prim[]
    isempty(title) || push!(prims, Label(_MARGIN, _MARGIN + 3.5, title; fs = 4.6, fill = T.faint, role = :title))
    push!(prims, Box(ox, oy, pw, ph; fill = T.panel, stroke = T.edge, sw = 0.5, role = :panel))
    lo, hi = isempty(y) ? (0.0, 1.0) : extrema(Float64.(y))
    if lo == hi
        lo, hi = lo - 0.5, hi + 0.5
    end
    pad = 0.08 * (hi - lo)
    lo, hi = lo - pad, hi + pad
    ticks = _ticks(lo, hi)
    ypos(v) = oy + ph - (v - lo) / (hi - lo) * ph
    for t in ticks
        push!(prims, Segment(ox, ypos(t), ox + pw, ypos(t); stroke = T.faint, sw = 0.2, role = :grid))
        push!(prims, Label(ox - 2, ypos(t) + 1.2, _num(t); fs = 3.4, anchor = :end, fill = T.text, role = :axis))
    end
    n = length(categories)
    for (i, cat) in enumerate(categories)
        push!(prims, Label(ox + pw * (i - 0.5) / n, oy + ph + 6, string(cat); fs = 3.6, anchor = :middle, fill = T.text, role = :axis))
    end
    isempty(ytitle) || push!(prims, Label(ox, oy - 2, ytitle; fs = 3.4, fill = T.faint, role = :axis))
    for i in eachindex(x)
        push!(prims, Disc(ox + pw * (x[i] - 0.5) / n, ypos(y[i]), 1.6; fill = _color(colors[i]), stroke = T.stroke, sw = 0.3, role = :point, ref = string(i)))
    end
    return Scene(prims, ox + pw + _MARGIN, oy + ph + 12 + _MARGIN, String(title), T.bg, (T.slot, T.faint))
end

# Round tick values inside [lo, hi], about five of them.
function _ticks(lo, hi)
    span = hi - lo
    raw = span / 5
    mag = 10.0^floor(log10(raw))
    step = mag * (raw / mag >= 5 ? 5 : raw / mag >= 2 ? 2 : 1)
    return collect(ceil(lo / step) * step:step:hi)
end
