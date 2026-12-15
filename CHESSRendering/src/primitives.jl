"""
    Prim

A drawing primitive in millimetres, y pointing down. A scene is a `Vector{Prim}`; [`to_svg`](@ref) is the
only place that knows about SVG. `role` says what the primitive is for (`:panel`, `:slot`, `:item`,
`:caption`, `:legend`, ...) and `ref` names the slot path or legend row it belongs to, so a scene can be
checked without rendering it.
"""
abstract type Prim end

"""
    Box(x, y, w, h; r, fill, stroke, sw, dash, role, ref, title)

A rectangle with corner `(x, y)`, width `w` and height `h`, with corner radius `r`. `dash` draws a dashed outline.
"""
struct Box <: Prim
    x::Float64
    y::Float64
    w::Float64
    h::Float64
    r::Float64
    fill::String
    stroke::String
    sw::Float64
    dash::Bool
    role::Symbol
    ref::String
    title::String
end

"""
    Disc(cx, cy, r; fill, stroke, sw, role, ref, title)

A circle with centre `(cx, cy)` and radius `r`.
"""
struct Disc <: Prim
    cx::Float64
    cy::Float64
    r::Float64
    fill::String
    stroke::String
    sw::Float64
    role::Symbol
    ref::String
    title::String
end

"""
    Segment(x1, y1, x2, y2; stroke, sw, role, ref)

A straight line from `(x1, y1)` to `(x2, y2)`.
"""
struct Segment <: Prim
    x1::Float64
    y1::Float64
    x2::Float64
    y2::Float64
    stroke::String
    sw::Float64
    role::Symbol
    ref::String
end

"""
    Path(d, bbox; fill, stroke, sw, role, ref)

An SVG path with data `d`. `bbox` is its bounding box `(x1, y1, x2, y2)`, so the scene can be sized without
parsing the path.
"""
struct Path <: Prim
    d::String
    bbox::NTuple{4,Float64}
    fill::String
    stroke::String
    sw::Float64
    role::Symbol
    ref::String
end

"""
    Label(x, y, text; fs, anchor, fill, bold, role, ref)

Text at `(x, y)` with font size `fs`. `anchor` is `:start`, `:middle` or `:end`.
"""
struct Label <: Prim
    x::Float64
    y::Float64
    text::String
    fs::Float64
    anchor::Symbol
    fill::String
    bold::Bool
    role::Symbol
    ref::String
end

Box(x, y, w, h; r = 0.0, fill = "none", stroke = "none", sw = 0.5, dash = false, role = :shape, ref = "", title = "") =
    Box(x, y, w, h, r, fill, stroke, sw, dash, role, ref, title)
Disc(cx, cy, r; fill = "none", stroke = "none", sw = 0.5, role = :shape, ref = "", title = "") =
    Disc(cx, cy, r, fill, stroke, sw, role, ref, title)
Segment(x1, y1, x2, y2; stroke = "#000000", sw = 0.3, role = :shape, ref = "") = Segment(x1, y1, x2, y2, stroke, sw, role, ref)
Path(d, bbox; fill = "none", stroke = "none", sw = 0.5, role = :shape, ref = "") =
    Path(String(d), Float64.(bbox), fill, stroke, sw, role, ref)
Label(x, y, text; fs = 3.6, anchor = :start, fill = "#000000", bold = false, role = :text, ref = "") =
    Label(x, y, String(text), fs, anchor, fill, bold, role, ref)

# --- text measurement and fitting ---------------------------------------------------------------------

# Average glyph width as a fraction of the font size, for a proportional sans-serif face.
function _charw(c::Char)
    c == ' ' && return 0.28
    c in "il.,:;'!|1tfjI()[]" && return 0.32
    c in "mwMW%@" && return 0.88
    isuppercase(c) && return 0.68
    isdigit(c) && return 0.56
    return 0.52
end

"""
    text_width(text, fs) -> Float64

Estimated width in mm of `text` set at font size `fs` mm.
"""
text_width(text::AbstractString, fs::Real) = fs * sum(_charw, text; init = 0.0)

# Greedy word wrap into lines no wider than `boxw`; `nothing` when a single word is too wide.
function _wrap(text::AbstractString, boxw::Real, fs::Real)
    text = replace(text, r"(\d) ([A-Za-zµ%]{1,3})\b" => s"\1 \2")    # keep a number with its unit
    lines, cur = String[], ""
    for w in split(text, ' ')
        text_width(w, fs) > boxw && return nothing
        cand = isempty(cur) ? String(w) : cur * " " * w
        if text_width(cand, fs) <= boxw
            cur = cand
        else
            push!(lines, cur)
            cur = String(w)
        end
    end
    isempty(cur) || push!(lines, cur)
    return lines
end

"""
    fit_text(text, boxw, boxh; fsmax = 5.0, fsmin = 3.0, maxlines = 4) -> (lines, fs) or nothing

Fit `text` into a box of `boxw` by `boxh` mm. The order of attempts is one line at `fsmax`, one line at a
smaller size down to `fsmin`, then wrapped onto at most `maxlines` lines. Returns `nothing` when none of
these fits, in which case the caller shows a number instead.
"""
function fit_text(text::AbstractString, boxw::Real, boxh::Real; fsmax = 5.0, fsmin = 3.0, maxlines = 4)
    text = replace(strip(String(text)), r"\s+" => " ")
    isempty(text) && return nothing
    fs = fsmax
    while fs >= fsmin - 1e-9
        text_width(text, fs) <= boxw && 1.2fs <= boxh && return ([text], fs)
        fs -= 0.2
    end
    fs = fsmax
    while fs >= fsmin - 1e-9
        ls = _wrap(text, boxw, fs)
        ls !== nothing && length(ls) <= maxlines && length(ls) * 1.2fs <= boxh && return (ls, fs)
        fs -= 0.2
    end
    return nothing
end

"""
    text_lines(x, cy, lines, fs; kw...) -> Vector{Label}

One `Label` per line, the block centred vertically on `cy`.
"""
function text_lines(x, cy, lines, fs; anchor = :middle, kw...)
    n = length(lines)
    y0 = cy - (n - 1) * 1.2fs / 2 + 0.35fs
    return [Label(x, y0 + (i - 1) * 1.2fs, l; fs = fs, anchor = anchor, kw...) for (i, l) in enumerate(lines)]
end

# --- bounds -------------------------------------------------------------------------------------------

"""
    bounds(p::Prim) -> (xmin, ymin, xmax, ymax)

Axis-aligned bounds of a primitive in mm. For text the width is an estimate from [`text_width`](@ref).
"""
bounds(p::Box) = (p.x, p.y, p.x + p.w, p.y + p.h)
bounds(p::Disc) = (p.cx - p.r, p.cy - p.r, p.cx + p.r, p.cy + p.r)
bounds(p::Path) = p.bbox
bounds(p::Segment) = (min(p.x1, p.x2), min(p.y1, p.y2), max(p.x1, p.x2), max(p.y1, p.y2))
function bounds(p::Label)
    w = text_width(p.text, p.fs)
    x0 = p.anchor === :middle ? p.x - w / 2 : p.anchor === :end ? p.x - w : p.x
    return (x0, p.y - 0.8p.fs, x0 + w, p.y + 0.2p.fs)
end

# --- SVG writer ---------------------------------------------------------------------------------------

_f(x) = string(round(x, digits = 2))
_esc(t) = replace(replace(replace(replace(string(t), "&" => "&amp;"), "<" => "&lt;"), ">" => "&gt;"), "\"" => "&quot;")

_svg(p::Box) = string("<rect x=\"", _f(p.x), "\" y=\"", _f(p.y), "\" width=\"", _f(p.w), "\" height=\"", _f(p.h), "\"",
    p.r > 0 ? " rx=\"$(_f(p.r))\"" : "", " fill=\"", p.fill, "\" stroke=\"", p.stroke, "\" stroke-width=\"", p.sw, "\"",
    p.dash ? " stroke-dasharray=\"2 1.5\"" : "",
    isempty(p.title) ? "/>" : "><title>$(_esc(p.title))</title></rect>")
_svg(p::Disc) = string("<circle cx=\"", _f(p.cx), "\" cy=\"", _f(p.cy), "\" r=\"", _f(p.r), "\" fill=\"", p.fill, "\" stroke=\"",
    p.stroke, "\" stroke-width=\"", p.sw, "\"", isempty(p.title) ? "/>" : "><title>$(_esc(p.title))</title></circle>")
_svg(p::Path) = string("<path d=\"", p.d, "\" fill=\"", p.fill, "\" stroke=\"", p.stroke, "\" stroke-width=\"", p.sw, "\"/>")
_svg(p::Segment) = string("<line x1=\"", _f(p.x1), "\" y1=\"", _f(p.y1), "\" x2=\"", _f(p.x2), "\" y2=\"", _f(p.y2),
    "\" stroke=\"", p.stroke, "\" stroke-width=\"", p.sw, "\"/>")
_svg(p::Label) = string("<text x=\"", _f(p.x), "\" y=\"", _f(p.y), "\" font-size=\"", _f(p.fs), "\" text-anchor=\"",
    p.anchor === :middle ? "middle" : p.anchor === :end ? "end" : "start", "\"", p.bold ? " font-weight=\"bold\"" : "",
    " fill=\"", p.fill, "\">", _esc(p.text), "</text>")

"""
    to_svg(prims, width, height; background = "#ffffff", title = "") -> String

Write primitives as a standalone SVG document whose view box is `width` by `height` mm. Primitives whose fill
is `"url(#hatch)"` are filled with a diagonal hatch in the `hatch` colours (background, line).
"""
function to_svg(prims::AbstractVector{<:Prim}, width::Real, height::Real; background = "#ffffff", title = "",
                hatch = ("#ffffff", "#9ca3af"))
    io = IOBuffer()
    println(io, "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 ", _f(width), " ", _f(height),
            "\" font-family=\"-apple-system, Helvetica, Arial, sans-serif\" role=\"img\" aria-label=\"", _esc(title), "\">")
    println(io, "<rect width=\"", _f(width), "\" height=\"", _f(height), "\" fill=\"", background, "\"/>")
    if any(p -> p isa Union{Box,Disc} && p.fill == "url(#hatch)", prims)
        println(io, "<defs><pattern id=\"hatch\" width=\"1.6\" height=\"1.6\" patternUnits=\"userSpaceOnUse\" patternTransform=\"rotate(45)\">",
                "<rect width=\"1.6\" height=\"1.6\" fill=\"", hatch[1], "\"/><line x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1.6\" stroke=\"", hatch[2],
                "\" stroke-width=\"0.45\"/></pattern></defs>")
    end
    for p in prims
        println(io, _svg(p))
    end
    println(io, "</svg>")
    return String(take!(io))
end
