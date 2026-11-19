
"""
    transfer!(donor::Well,recipient::Well,quantity::Union{Unitful.Volume,Unitful.Mass,Biomass},configuration::String="";instrument=nothing,aseptic=true,class=nothing)

Remove `quantity` from `donor` and move it to `recipient`

With `class` set to `Liquid`, `Solid`, `Organism` or `Solution`, only that class of component is moved, as in
[`withdraw!`](@ref); `quantity` is then a volume, mass or [`Biomass`](@ref) of that class. The default `nothing`
moves a proportional slice of everything.

With `aseptic=true` (the default) `recipient` is sterile afterwards only if `donor` and `recipient` were both
sterile ([`is_sterile`](@ref)) before; `donor` is unchanged. With `aseptic=false` both wells are not sterile
afterwards.

`transfer!` mutates the donor and recipient in place. To preview this without mutating either well,
see [`build_location`](@ref) (or CHESSDatabase's `reconstruct_location`). See [`_check_capability`](@ref) for
`instrument`.
"""
function transfer!(donor::Well,recipient::Well,quantity::Union{Unitful.Volume,Unitful.Mass,Biomass},configuration::String="";instrument::Union{Location,Nothing}=nothing,aseptic::Bool=true,class=nothing)
    _check_capability(instrument,transfer!)
    sterile_after=aseptic && is_sterile(donor) && is_sterile(recipient)
    deposit!(recipient,withdraw!(donor,quantity;class))
    recipient.sterile=sterile_after
    aseptic || (donor.sterile=false)
    nothing
end
