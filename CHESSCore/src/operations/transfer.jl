
"""
    transfer!(donor::Well,recipient::Well,quantity::Union{Unitful.Volume,Unitful.Mass},configuration::String="";instrument=nothing,aseptic=true)

Remove `quantity` from `donor` and move it to `recipient`

With `aseptic=true` (the default) `recipient` is sterile afterwards only if `donor` and `recipient` were both
sterile ([`is_sterile`](@ref)) before; `donor` is unchanged. With `aseptic=false` both wells are not sterile
afterwards.

`transfer!` mutates the donor and recipient in place. To preview this without mutating either well,
see [`build_location`](@ref) (or CHESSDatabase's `reconstruct_location`). See [`_check_capability`](@ref) for
`instrument`.
"""
function transfer!(donor::Well,recipient::Well,quantity::Union{Unitful.Volume,Unitful.Mass},configuration::String="";instrument::Union{Location,Nothing}=nothing,aseptic::Bool=true)
    _check_capability(instrument,transfer!)
    sterile_after=aseptic && is_sterile(donor) && is_sterile(recipient)
    deposit!(recipient,withdraw!(donor,quantity))
    recipient.sterile=sterile_after
    aseptic || (donor.sterile=false)
    nothing
end
