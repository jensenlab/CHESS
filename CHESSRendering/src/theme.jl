"""
    Theme

Colours for one rendering style. Every colour is a `"#rrggbb"` string. `cats` is the cycle of fills
used for items in a scene.
"""
struct Theme
    bg::String
    panel::String
    edge::String
    slot::String
    stroke::String
    text::String
    faint::String
    accent::String
    cats::Vector{String}
end

_hex(c) = "#" * join(lpad.(string.(round.(Int, 255 .* (Float64(c.r), Float64(c.g), Float64(c.b))), base = 16), 2, '0'))
_hex_rgb(h) = (parse(Int, h[2:3], base = 16), parse(Int, h[4:5], base = 16), parse(Int, h[6:7], base = 16))
_rgb_hex(c) = "#" * join(lpad.(string.(round.(Int, c), base = 16), 2, '0'))

_set3() = _hex.(ColorBrewer.palette("Set3", 12))
_darken(h, k) = _rgb_hex(_hex_rgb(h) .* k)

"""
    LIGHT, DARK

The two built-in themes. Item fills come from the ColorBrewer `Set3` palette; the dark theme darkens them.
"""
const LIGHT = Theme("#ffffff", "#f3f4f6", "#6b7280", "#ffffff", "#6b7280", "#111827", "#9ca3af", "#d1342f", _set3())
const DARK = Theme("#111827", "#1f2937", "#9ca3af", "#0b1220", "#6b7280", "#f3f4f6", "#6b7280", "#ff6b63",
                   _darken.(_set3(), 0.72))

"""
    scene_theme(x) -> Theme

`:light` and `:dark` give the built-in themes; a `Theme` is returned as is.
"""
scene_theme(t::Theme) = t
scene_theme(s::Symbol) = s === :light ? LIGHT : s === :dark ? DARK : throw(ArgumentError("unknown theme :$s, expected :light or :dark"))

item_color(t::Theme, i::Integer) = t.cats[mod1(i, length(t.cats))]

# Relative luminance of a "#rrggbb" string, 0 (black) to 1 (white).
function luminance(h::AbstractString)
    r, g, b = _hex_rgb(h)
    return (0.299r + 0.587g + 0.114b) / 255
end

# A colour as a string: strings (hex or CSS names) pass through, colour objects with r, g, b fields become hex.
_color(c::AbstractString) = String(c)
_color(c) = _hex(c)

# Text colour that reads on the given fill. A fill that is not "#rrggbb" gets the theme's text colour.
function on_fill(t::Theme, fill::AbstractString)
    occursin(r"^#[0-9a-fA-F]{6}$", fill) || return t.text
    return luminance(fill) > 0.55 ? "#111827" : "#ffffff"
end

_resolve_theme(x) = scene_theme(x)
