"""
    WellGrid(rows, cols; name = "", pitch, width, height, x0, y0, shape, well, corner_radius, chamfer, bottom_chamfer,
             corner, body = :plate, slotted = false, socket, marks = [])

The geometry of a plate of wells in mm: `rows` by `cols` wells on a `pitch` (a number, or `(dx, dy)`), the first
well (A1) centred on `(x0, y0)`, inside a `width` by `height` footprint. Wells are `:circle` (diameter `well`) or
`:rect` (`well` is a number or `(w, h)`, rounded by `corner_radius`).

Left out, the values follow the SBS plate: a 9 mm pitch (4.5 mm above 8 by 12) in a 127.76 by 85.48 mm footprint
with the wells centred, a 6 mm chamfer at the A1 corner and 3 mm rounded corners. A grid too large for the SBS
footprint grows it. These defaults make a labware whose dimensions are not known yet draw as a generic plate.

`chamfer` cuts the A1 corner and `bottom_chamfer` (0 by default) cuts the two corners on the bottom edge (the H row),
each by that leg length.

`body` is the outline: `:plate` (a rectangle with the chamfers and rounded corners) or `:round` (a circle of
diameter `width`, for a bottle, tube or tip seen from above; `height` is taken equal to `width`). With
`slotted = true` the wells are the dashed outlines of empty positions in a holder rather than filled wells.
`socket` is `nothing` or the `(w, h)` of a square pocket drawn around every well of a holder, for a rack with square
sockets that hold round tubes.
`marks` lists diameters of concentric circles drawn at the centre of a one-well grid, for a neck, a cap or the
orifice of a tip.
"""
struct WellGrid
    name::String
    rows::Int
    cols::Int
    width::Float64
    height::Float64
    chamfer::Float64
    bottom_chamfer::Float64
    corner::Float64
    x0::Float64
    y0::Float64
    dx::Float64
    dy::Float64
    shape::Symbol
    ww::Float64
    wh::Float64
    wr::Float64
    body::Symbol
    slotted::Bool
    socket::NTuple{2,Float64}
    marks::Vector{Float64}
end

function WellGrid(rows::Integer, cols::Integer; name::AbstractString = "", pitch = nothing,
                  width = nothing, height = nothing, x0 = nothing, y0 = nothing, shape = nothing,
                  well = nothing, corner_radius = nothing, chamfer = 6.0, bottom_chamfer = 0.0, corner = 3.0,
                  body::Symbol = :plate, slotted::Bool = false, socket = nothing, marks = Float64[])
    body in (:plate, :round) || throw(ArgumentError("well grid body must be :plate or :round, got :$body"))
    if body === :round
        d = width === nothing ? (height === nothing ? SBS_FOOTPRINT[2] : height) : width
        width = height = d
    end
    rows >= 1 && cols >= 1 || throw(ArgumentError("a well grid needs at least one row and one column"))
    p = pitch === nothing ? (rows <= 8 && cols <= 12 ? 9.0 : rows <= 16 && cols <= 24 ? 4.5 : 9.0) : pitch
    dx, dy = p isa Tuple ? Float64.(p) : (Float64(p), Float64(p))
    shape = shape === nothing ? (min(dx, dy) < 6 ? :rect : :circle) : shape
    shape in (:circle, :rect) || throw(ArgumentError("well shape must be :circle or :rect, got :$shape"))
    ww, wh = well === nothing ? (0.77 * min(dx, dy), 0.77 * min(dx, dy)) :
             well isa Tuple ? Float64.(well) : (Float64(well), Float64(well))
    shape === :circle && (wh = ww)
    wr = corner_radius === nothing ? (shape === :rect ? 0.15 * min(ww, wh) : 0.0) : Float64(corner_radius)
    spanx, spany = dx * (cols - 1), dy * (rows - 1)
    W = width === nothing ? max(SBS_FOOTPRINT[1], spanx + 2 * 14.38) : Float64(width)
    H = height === nothing ? max(SBS_FOOTPRINT[2], spany + 2 * 11.24) : Float64(height)
    return WellGrid(String(name), rows, cols, W, H, Float64(chamfer), Float64(bottom_chamfer), Float64(corner),
                    x0 === nothing ? (W - spanx) / 2 : Float64(x0), y0 === nothing ? (H - spany) / 2 : Float64(y0),
                    dx, dy, shape, ww, wh, wr, body, slotted,
                    socket === nothing ? (0.0, 0.0) : Float64.(Tuple(socket)), Float64.(marks))
end

Base.size(g::WellGrid) = (g.rows, g.cols)
well_xy(g::WellGrid, r::Integer, c::Integer) = (g.x0 + g.dx * (c - 1), g.y0 + g.dy * (r - 1))
well_name(r::Integer, c::Integer) = string(letter_code(r), c)

"""
    SlotLayout(g::WellGrid)

The wells of a grid as a layout of slots named "A1", "A2", ..., with the plate's footprint as its extent.
"""
SlotLayout(g::WellGrid) = SlotLayout(g.name, g.width, g.height,
    [Slot(well_name(r, c), well_xy(g, r, c)..., g.ww, g.wh; shape = g.shape, pad = 0.0) for r in 1:g.rows for c in 1:g.cols])

# Plate outline: a chamfer at the A1 (top-left) corner, an optional chamfer at each bottom corner, and rounded
# other corners.
function _outline(g::WellGrid)
    W, H, c, b, r = g.width, g.height, g.chamfer, g.bottom_chamfer, g.corner
    top_left = c > 0 ? "M $c 0" : "M $r 0"
    top_right = "L $(W - r) 0 A $r $r 0 0 1 $W $r"
    bottom_right = b > 0 ? "L $W $(H - b) L $(W - b) $H" : "L $W $(H - r) A $r $r 0 0 1 $(W - r) $H"
    bottom_left = b > 0 ? "L $b $H L 0 $(H - b)" : "L $r $H A $r $r 0 0 1 0 $(H - r)"
    tail = c > 0 ? "L 0 $c Z" : "L 0 $r A $r $r 0 0 1 $r 0 Z"
    return "$top_left $top_right $bottom_right $bottom_left $tail"
end

_present(x) = !(x === nothing || x === missing)

# One well as a primitive, `d` mm smaller on every side (negative grows it).
function _well(g::WellGrid, x, y, d; kw...)
    if g.slotted
        r = g.shape === :circle ? g.ww / 2 : g.wr
        return Box(x - g.ww / 2 + d, y - g.wh / 2 + d, max(g.ww - 2d, 0.2), max(g.wh - 2d, 0.2); r = r, dash = true, kw...)
    end
    g.shape === :circle && return Disc(x, y, max(g.ww / 2 - d, 0.1); kw...)
    return Box(x - g.ww / 2 + d, y - g.wh / 2 + d, max(g.ww - 2d, 0.2), max(g.wh - 2d, 0.2); r = max(g.wr - d, 0.3), kw...)
end

"""
    grid_scene(g::WellGrid; values, fills, labels, states, halos, colormap, clim, bar_title, legend,
               theme = :light, title = g.name) -> Scene

Draw a plate of wells. All matrices have the shape of the grid.

- `values`: numbers coloured through `colormap` (a ColorBrewer name, default `"Blues"`, or a [`Colormap`](@ref))
  between `clim` (default the range of the values). `missing`, `nothing` and `NaN` are drawn as empty wells. A
  colour bar with `bar_title` is added below the plate.
- `fills`: `"#rrggbb"` strings for categorical colouring. A fill takes precedence over a value.
- `labels`: text drawn in a well when it fits, using [`fit_text`](@ref).
- `states`: `:inactive` draws a well hatched (not in use), `:highlight` draws it in the accent colour.
- `halos`: a colour that outlines a well flush inside its edge, to mark a role without hiding the fill.
- `legend`: `color => text` pairs listed beside the plate.

Row letters and column numbers sit on the plate body, and are left out for a single well.
"""
function grid_scene(g::WellGrid; values = nothing, fills = nothing, labels = nothing, states = nothing,
                    halos = nothing, colormap = "Blues", clim = nothing, bar_title::AbstractString = "",
                    legend::AbstractVector = Pair{String,String}[], theme = :light, title::AbstractString = g.name)
    T = scene_theme(theme)
    for (n, m) in (("values", values), ("fills", fills), ("labels", labels), ("states", states), ("halos", halos))
        m === nothing || size(m) == size(g) || throw(DimensionMismatch("$n has size $(size(m)) but the grid is $(size(g))"))
    end
    cm = colormap isa Colormap ? colormap : ramp(colormap; theme = T === DARK ? :dark : :light)
    lo, hi = clim === nothing ? (values === nothing ? (0.0, 1.0) : _clim(values)) : Float64.(clim)
    unit(v) = hi == lo ? 0.5 : (v - lo) / (hi - lo)

    prims = Prim[]
    top = isempty(title) ? 0.0 : 8.0
    ox, oy = _MARGIN, _MARGIN + top
    isempty(title) || push!(prims, Label(_MARGIN, _MARGIN + 3.5, title; fs = 4.6, fill = T.faint, role = :title))
    if g.body === :round
        push!(prims, Disc(ox + g.width / 2, oy + g.height / 2, g.width / 2; fill = T.panel, stroke = T.edge, sw = 0.6, role = :panel))
    else
        push!(prims, Path(_shift(_outline(g), ox, oy), (ox, oy, ox + g.width, oy + g.height); fill = T.panel, stroke = T.edge, sw = 0.6, role = :panel))
    end

    if g.rows * g.cols > 1
        mx, my = (g.x0 - g.ww / 2) / 2, (g.y0 - g.wh / 2) / 2
        fs = min(clamp(0.4 * min(g.dx, g.dy), 2.4, 6.0), 1.5 * mx, 1.5 * my)
        for c in 1:g.cols
            g.cols > 1 || break
            push!(prims, Label(ox + well_xy(g, 1, c)[1], oy + my + 0.35fs, string(c); fs = fs, anchor = :middle, fill = T.faint, role = :axis))
        end
        for r in 1:g.rows
            g.rows > 1 || break
            push!(prims, Label(ox + mx, oy + well_xy(g, r, 1)[2] + 0.35fs, letter_code(r); fs = fs, anchor = :middle, fill = T.faint, role = :axis))
        end
    end

    m = min(g.ww, g.wh)
    for r in 1:g.rows, c in 1:g.cols
        x, y = ox + well_xy(g, r, c)[1], oy + well_xy(g, r, c)[2]
        ref = well_name(r, c)
        g.socket[1] > 0 && push!(prims, Box(x - g.socket[1] / 2, y - g.socket[2] / 2, g.socket[1], g.socket[2]; r = 1.0, stroke = T.edge, sw = 0.3, dash = true, role = :socket, ref = ref))
        st = states === nothing ? nothing : states[r, c]
        fill = T.slot
        v = values === nothing ? nothing : values[r, c]
        if v isa Real && isfinite(v)
            fill = sample(cm, unit(v))
        end
        f = fills === nothing ? nothing : fills[r, c]
        _present(f) && (fill = _color(f))
        stroke = T.stroke
        if st === :inactive
            fill, stroke = "url(#hatch)", T.faint
        elseif st === :highlight
            stroke = T.accent
        end
        push!(prims, _well(g, x, y, 0.0; fill = fill, stroke = stroke, sw = st === :highlight ? 1.1 : clamp(0.1m, 0.2, 0.45), role = :well, ref = ref))
        h = halos === nothing ? nothing : halos[r, c]
        _present(h) && push!(prims, _well(g, x, y, 0.55; fill = "none", stroke = _color(h), sw = 1.1, role = :halo, ref = ref))
        lb = labels === nothing ? nothing : labels[r, c]
        if _present(lb) && m >= 5.0 && st !== :inactive
            fit = fit_text(string(lb), (_present(h) ? 0.78 : 0.88) * g.ww, 0.8 * g.wh; fsmax = min(5.5, 0.5m), fsmin = 2.4)
            fit === nothing || append!(prims, text_lines(x, y, fit[1], fit[2]; fill = on_fill(T, fill), role = :label, ref = ref))
        end
    end

    for d in g.marks
        push!(prims, Disc(ox + g.width / 2, oy + g.height / 2, d / 2; fill = "none", stroke = T.edge, sw = 0.4, role = :mark))
    end

    width, height = max(2 * _MARGIN + g.width, 2 * _MARGIN + text_width(title, 4.6)), oy + g.height + _MARGIN
    if !isempty(legend)
        lx = ox + g.width + 6.0
        row = 0
        for (col, txt) in legend
            ry = oy + 3 + row * _ROW
            push!(prims, Disc(lx + 2.4, ry, 2.4; fill = _color(col), stroke = T.stroke, sw = 0.3, role = :legend))
            push!(prims, Label(lx + 7.4, ry + 1.2, txt; fs = _LEGEND_FS, fill = T.text, role = :legend))
            width = max(width, lx + 7.4 + text_width(txt, _LEGEND_FS) + _MARGIN)
            row += 1
        end
    end
    if values !== nothing && any(v -> v isa Real && isfinite(v), values)
        by = oy + g.height + 7.0
        n = 40
        bw = 80.0
        for k in 0:n-1
            push!(prims, Box(ox + bw * k / n, by, bw / n + 0.05, 3.6; fill = sample(cm, (k + 0.5) / n), role = :colorbar))
        end
        push!(prims, Box(ox, by, bw, 3.6; stroke = T.edge, sw = 0.3, role = :colorbar))
        push!(prims, Label(ox, by + 8, _num(lo); fs = 3.2, fill = T.text, role = :colorbar))
        push!(prims, Label(ox + bw, by + 8, _num(hi); fs = 3.2, anchor = :end, fill = T.text, role = :colorbar))
        isempty(bar_title) || push!(prims, Label(ox + bw / 2, by + 8, bar_title; fs = 3.2, anchor = :middle, fill = T.faint, role = :colorbar))
        height = by + 12 + _MARGIN
    end
    return Scene(prims, width, height, String(title), T.bg, (T.slot, T.faint))
end

function _num(x)
    y = round(x, sigdigits = 3)
    return isinteger(y) && abs(y) < 1e15 ? string(Int(y)) : string(y)
end

# Translate every coordinate pair of an outline written with absolute commands (M, L, A) by (dx, dy).
function _shift(d::AbstractString, dx, dy)
    toks = split(d)
    out, i = String[], 1
    while i <= length(toks)
        t = toks[i]
        if t == "M" || t == "L"
            append!(out, [t, string(parse(Float64, toks[i + 1]) + dx), string(parse(Float64, toks[i + 2]) + dy)])
            i += 3
        elseif t == "A"
            append!(out, [t, toks[i + 1], toks[i + 2], toks[i + 3], toks[i + 4], toks[i + 5],
                          string(parse(Float64, toks[i + 6]) + dx), string(parse(Float64, toks[i + 7]) + dy)])
            i += 8
        else
            push!(out, t)
            i += 1
        end
    end
    return join(out, " ")
end
