"""
    Entry(path, name; kind = "", details = Pair{String,String}[])

One item placed in a layout: `path` is the slot path, outermost first (a string for a top-level slot), `name`
is what the item is called, `kind` is its kind of labware, and `details` are further label/value pairs that
become extra legend columns.
"""
struct Entry
    path::Vector{String}
    name::String
    kind::String
    details::Vector{Pair{String,String}}
end

function Entry(path, name::AbstractString; kind::AbstractString = "", details = Pair{String,String}[])
    p = path isa AbstractString ? [String(path)] : String.(collect(path))
    return Entry(p, String(name), String(kind), [String(k) => String(v) for (k, v) in details])
end

"""
    Scene

Primitives of a finished picture together with its size in mm. Turn it into text with [`to_svg`](@ref).
"""
struct Scene
    prims::Vector{Prim}
    width::Float64
    height::Float64
    title::String
    background::String
    hatch::Tuple{String,String}
end

to_svg(s::Scene) = to_svg(s.prims, s.width, s.height; background = s.background, title = s.title, hatch = s.hatch)
Base.show(io::IO, ::MIME"image/svg+xml", s::Scene) = print(io, to_svg(s))
Base.show(io::IO, s::Scene) = print(io, "Scene(", length(s.prims), " primitives, ", round(s.width, digits = 1), " x ", round(s.height, digits = 1), " mm)")

const _MARGIN = 6.0
const _ROW = 7.0
const _LEGEND_FS = 3.6

_slot_box(s::Slot, cx, cy, ref, T::Theme) = Box(cx - s.w / 2, cy - s.h / 2, s.w, s.h; r = s.shape === :circle ? min(s.w, s.h) / 2 : 4.0,
    stroke = isempty(s.fixture) ? T.edge : T.faint, dash = true, role = :slot, ref = ref)

# `text` as (lines, font size) that fits `maxw` mm wide, never clipped: wrapped at spaces and after underscores onto at
# most `maxlines` lines, and shrunk below `fsmin` when even that does not fit.
function caption_lines(text::AbstractString, maxw::Real; fsmax = 3.8, fsmin = 2.8, maxlines = 2)
    text = replace(strip(String(text)), r"\s+" => " ")
    f = fit_text(text, maxw, 1.2 * fsmax * maxlines; fsmax = fsmax, fsmin = fsmin, maxlines = maxlines)
    f === nothing || return f
    f = fit_text(replace(text, "_" => "_ "), maxw, 1.2 * fsmax * maxlines; fsmax = fsmax, fsmin = fsmin, maxlines = maxlines)
    f === nothing || return ([replace(l, "_ " => "_") for l in f[1]], f[2])
    return ([text], max(1.6, min(fsmin, maxw / max(text_width(text, 1.0), 1e-9))))
end

# Captions sit above a top-level slot and inside a nested one, so that the name of a cell never lands on a
# neighbour's border. A name wider than its slot wraps.
function _draw_slots!(prims, slots, ox, oy, prefix, T, captions)
    for s in slots
        cx, cy = ox + s.x, oy + s.y
        ref = isempty(prefix) ? s.name : prefix * "/" * s.name
        push!(prims, _slot_box(s, cx, cy, ref, T))
        shown = isempty(s.label) ? s.name : s.label
        if captions && !isempty(shown)
            if isempty(prefix)
                lines, fs = caption_lines(shown, max(s.w, 40.0))
                append!(prims, text_lines(cx, cy - s.h / 2 - 1.2 - length(lines) * 0.6fs, lines, fs; anchor = :middle, fill = T.faint, role = :caption, ref = ref))
            else
                inner_w = s.shape === :circle ? 0.78 * min(s.w, s.h) : s.w - 2.0
                lines, fs = caption_lines(shown, inner_w; fsmax = 3.4, fsmin = 2.2, maxlines = 2)
                ty = s.shape === :circle || !isempty(s.fixture) ? cy - (isempty(s.fixture) ? 0.0 : 4.0) : cy - s.h / 2 + 1.0 + 0.6fs * length(lines)
                append!(prims, text_lines(cx, ty, lines, fs; anchor = :middle, fill = T.faint, role = :caption, ref = ref))
            end
        end
        if !isempty(s.fixture)
            lines, fs = caption_lines(s.fixture, s.w - 4.0; fsmax = 4.2, fsmin = 2.4, maxlines = 2)
            append!(prims, text_lines(cx, cy + 1.0, lines, fs; anchor = :middle, fill = T.faint, role = :fixture, ref = ref))
        end
        _draw_slots!(prims, s.inner, cx, cy, ref, T, captions)
    end
    return prims
end

function _draw_item!(prims, s::Slot, cx, cy, ref, e::Entry, i, T)
    e = Entry(e.path, display_name(e.name); kind = e.kind, details = e.details)
    col = item_color(T, i)
    tc = on_fill(T, col)
    if s.shape === :circle
        d = min(s.w, s.h) - 2s.pad
        push!(prims, Disc(cx, cy, d / 2; fill = col, stroke = T.stroke, sw = 0.45, role = :item, ref = ref, title = e.name))
        fit = fit_text(e.name, 0.72d, 0.66d)
        boxw, fs_num = 0.72d, 7.0
    else
        iw, ih = s.w - 2s.pad, s.h - 2s.pad
        push!(prims, Box(cx - iw / 2, cy - ih / 2, iw, ih; r = 3.0, fill = col, stroke = T.stroke, sw = 0.45, role = :item, ref = ref, title = e.name))
        fit = fit_text(e.name, 0.84iw, 0.5ih; fsmax = 5.5)
        boxw, fs_num = 0.84iw, 8.0
    end
    if fit === nothing
        push!(prims, Label(cx, cy + 0.35fs_num, string(i); fs = fs_num, anchor = :middle, fill = tc, bold = true, role = :number, ref = ref))
    else
        append!(prims, text_lines(cx, cy, fit[1], fit[2]; fill = tc, role = :name, ref = ref))
    end
    return fit !== nothing
end

"""
    scene(layout::SlotLayout; entries = Entry[], theme = :light, title = layout.name, captions = true) -> Scene

Draw `layout` with `entries` placed in its slots, followed by a legend with one row per entry.

Each entry shows its name inside its slot when the name fits (see [`fit_text`](@ref)) and its number in the
legend otherwise; every entry has a legend row either way. The legend columns are the item number, name, slot
path, kind, and one column for each distinct key in the entries' `details`. Errors if an entry names a slot that
does not exist, a slot that holds a fixture, a slot of another kind, or a slot that is already taken.
"""
function scene(layout::SlotLayout; entries::AbstractVector{Entry} = Entry[], theme = :light,
               title::AbstractString = layout.name, captions::Bool = true)
    T = _resolve_theme(theme)
    prims = Prim[]
    W, H = layout.width, layout.height
    top = isempty(title) ? 0.0 : 8.0
    ox, oy = _MARGIN, _MARGIN + top
    isempty(title) || push!(prims, Label(_MARGIN, _MARGIN + 3.5, title; fs = 4.6, fill = T.faint, role = :title))

    push!(prims, Box(ox, oy, W, H; r = 8.0, fill = T.panel, stroke = T.edge, sw = 0.6, role = :panel))
    _draw_slots!(prims, layout.slots, ox, oy, "", T, captions)
    if layout.front !== nothing
        fx, fy, arrow = layout.front === :bottom ? (ox + W / 2, oy + H - 3, "▼") :
                        layout.front === :top ? (ox + W / 2, oy + 6, "▲") :
                        layout.front === :left ? (ox + 8, oy + H / 2, "◀") : (ox + W - 8, oy + H / 2, "▶")
        push!(prims, Label(fx, fy, arrow * " Front (operator)"; fs = 4.0, anchor = :middle, fill = T.faint, role = :front))
    end

    seen = Set{String}()
    for (i, e) in enumerate(entries)
        s, sx, sy = find_slot(layout, e.path)
        ref = join(e.path, "/")
        isempty(s.fixture) || throw(ArgumentError("slot \"$ref\" holds a fixture ($(s.fixture)) and cannot take \"$(e.name)\""))
        isempty(s.accepts) || e.kind in s.accepts ||
            throw(ArgumentError("slot \"$ref\" accepts $(s.accepts) but \"$(e.name)\" is a $(repr(e.kind))"))
        ref in seen && throw(ArgumentError("slot \"$ref\" is used by more than one entry"))
        push!(seen, ref)
        _draw_item!(prims, s, ox + sx, oy + sy, ref, e, i, T)
    end

    width = max(2 * _MARGIN + W, 2 * _MARGIN + text_width(title, 4.6))
    height = oy + H + _MARGIN
    if !isempty(entries)
        lw, lh = _legend!(prims, entries, _MARGIN, oy + H + 10.0, T)
        width = max(width, 2 * _MARGIN + lw)
        height = oy + H + 10.0 + lh + _MARGIN
    end
    return Scene(prims, width, height, String(title), T.bg, (T.slot, T.faint))
end

# Draw the legend with its top-left corner at (x, y); returns its width and height.
function _legend!(prims, entries, x, y, T)
    keys = String[]
    for e in entries, (k, _) in e.details
        k in keys || push!(keys, k)
    end
    heads = vcat(["Name", "Slot", "Kind"], keys)
    cols = [[display_name(e.name), join(display_name.(e.path), "/"), display_name(e.kind), [get(Dict(e.details), k, "") for k in keys]...] for e in entries]
    gap = 8.0
    xs = Float64[x + 8.0]
    for (j, h) in enumerate(heads)
        w = 1.1 * max(text_width(h, _LEGEND_FS), maximum(text_width(c[j], _LEGEND_FS) for c in cols))
        push!(xs, xs[end] + w + gap)
    end
    totalw = xs[end] - gap - x
    push!(prims, Segment(x, y - 4.5, x + totalw, y - 4.5; stroke = T.edge, role = :legend, ref = "header"))
    push!(prims, Label(x + 2.6, y, "No."; fs = 3.2, anchor = :middle, fill = T.faint, bold = true, role = :legend, ref = "header"))
    for (j, h) in enumerate(heads)
        push!(prims, Label(xs[j], y, h; fs = _LEGEND_FS, fill = T.faint, bold = true, role = :legend, ref = "header"))
    end
    for (i, e) in enumerate(entries)
        ry = y + i * _ROW
        ref = join(e.path, "/")
        col = item_color(T, i)
        push!(prims, Disc(x + 2.6, ry - 1.2, 2.6; fill = col, stroke = T.stroke, sw = 0.3, role = :legend, ref = ref))
        push!(prims, Label(x + 2.6, ry, string(i); fs = 3.2, anchor = :middle, fill = on_fill(T, col), bold = true, role = :legend, ref = ref))
        for (j, c) in enumerate(cols[i])
            push!(prims, Label(xs[j], ry, c; fs = _LEGEND_FS, fill = T.text, role = :legend, ref = ref))
        end
    end
    return totalw, length(entries) * _ROW + 4.5
end
