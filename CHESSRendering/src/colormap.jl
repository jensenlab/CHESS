"""
    Colormap(stops)

A ramp of `"#rrggbb"` stops, sampled with [`sample`](@ref) at positions from 0 to 1.
"""
struct Colormap
    stops::Vector{String}
end

# Palettes the heatmaps use, by ColorBrewer name. Anything not listed is treated as sequential.
const _DIVERGING = ("BrBG", "PiYG", "PRGn", "PuOr", "RdBu", "RdGy", "RdYlBu", "RdYlGn", "Spectral")

# Lightness-swap for the dark theme: keep the hue, mirror the luminance so that the middle of a diverging ramp
# is dark and the extremes are bright.
function _swap_lightness(h::AbstractString)
    c = collect(_hex_rgb(h))
    L = luminance(h)
    L2 = clamp(1.08 - L, 0.12, 0.88)
    if L2 < L
        c = c .* (L2 / max(L, 1e-6))
    else
        c = c .+ (255 .- c) .* ((L2 - L) / max(1 - L, 1e-6))
    end
    return _rgb_hex(clamp.(c, 0, 255))
end

# Lift the dark end of a ramp off the dark panel so that the smallest values stay visible.
_lift(h, k = 0.18) = _rgb_hex(_hex_rgb(h) .+ (255 .- collect(_hex_rgb(h))) .* k)

"""
    ramp(name = "Blues"; theme = :light, n = 9) -> Colormap

A ramp from the ColorBrewer palette `name` with `n` stops. For the light theme the palette is used as is. For
the dark theme a sequential palette is reversed when it starts light, so that more is brighter on the dark panel,
and a diverging palette swaps its lightness so that its midpoint is dark.
"""
function ramp(name::AbstractString = "Blues"; theme = :light, n::Integer = 9)
    T = scene_theme(theme)
    stops = _hex.(ColorBrewer.palette(name, n))
    if T === LIGHT
        return Colormap(stops)
    elseif name in _DIVERGING
        return Colormap(_swap_lightness.(stops))
    end
    luminance(stops[1]) > luminance(stops[end]) && reverse!(stops)
    return Colormap(_lift.(stops))
end

"""
    sample(cm::Colormap, t) -> String

The colour at position `t` (clamped to 0 to 1) along `cm`, interpolated between stops.
"""
function sample(cm::Colormap, t::Real)
    t = clamp(Float64(t), 0.0, 1.0)
    n = length(cm.stops) - 1
    i = min(floor(Int, t * n) + 1, n)
    fr = t * n - (i - 1)
    a, b = collect(_hex_rgb(cm.stops[i])), collect(_hex_rgb(cm.stops[i + 1]))
    return _rgb_hex(a .+ (b .- a) .* fr)
end

# Colour limits for a set of values. A range that is only floating-point noise is pinned to 0 .. max, because a
# degenerate range would map every value to the same position.
function _clim(values)
    finite = [Float64(v) for v in values if v isa Real && isfinite(v)]
    isempty(finite) && return (0.0, 1.0)
    lo, hi = extrema(finite)
    hi - lo <= 1e-9 * max(abs(hi), abs(lo), 1.0) && return (min(0.0, lo), max(hi, floatmin()))
    return (lo, hi)
end
