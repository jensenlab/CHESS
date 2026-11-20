module PourfectoCHESSProtocolsExt

using Pourfecto, CHESSProtocols, CHESSCore, Unitful

"""
    CHESSProtocols.pourcast_transfers(p::Pourcast)

The transfers of `p` as `(source, destination, quantity)` named tuples for a `pourcast` step. Sources and
targets are wells of the labware in `source_labware(p)` and `target_labware(p)`, referenced by the labware
name as the role, so a protocol binds a role of that name to each labware. A quantity is in the source's
planning unit: microliters of a liquid or milligrams of a powder. Transfers are listed by target, then by
source, and amounts that round to zero at the scheduler's volume threshold are left out.
"""
function CHESSProtocols.pourcast_transfers(p::Pourfecto.Pourcast)
    V = Pourfecto.transfers(p)
    S = Pourfecto.source_stocks(p)
    T = Pourfecto.target_stocks(p)
    sources = vcat(Pourfecto.well_names.(Pourfecto.source_labware(p))...)
    targets = vcat(Pourfecto.well_names.(Pourfecto.target_labware(p))...)
    length(sources) == length(S) && length(targets) == length(T) ||
        throw(CHESSProtocols.StepError("the pourcast's labware do not match its stocks (the labware are optional in a Pourcast)"))
    out = NamedTuple{(:source, :destination, :quantity),Tuple{CHESSProtocols.LocRef,CHESSProtocols.LocRef,Any}}[]
    for t in eachindex(T), s in eachindex(S)
        q = V[s, t]
        q > 0 || continue
        push!(out, (source = CHESSProtocols.LocRef(sources[s][1], [sources[s][2]]),
                    destination = CHESSProtocols.LocRef(targets[t][1], [targets[t][2]]),
                    quantity = q * Pourfecto.amount_unit(S[s]) / unit(q)))
    end
    return out
end

end
