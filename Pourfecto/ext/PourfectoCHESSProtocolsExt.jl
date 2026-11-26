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

"""
    CHESSProtocols.pourcast_steps(p::Pourcast, roles; id_prefix = "pour", bench = "bench", packing_method = Pourfecto.packing_greedy)

One `pourcast` step per configuration and deck layout of `p`, built the way `Pourfecto.compile` lays out its
protocols: the labware that must share a deck are packed with `packing_method`, and every source and target
pair of a layout is transferred in the first layout that holds it. `roles` maps role names to the labware
`p` was solved for (matched by identity), and holds the handler of each configuration that has an
instrument product (matched by product name), with each deck position checked against the handler's open slots (the handler picks the slot a labware sits in). A
configuration without an instrument product, such as a hand pipette, has no handler.

With `image_dir`, a picture of each deck layout (`Pourfecto.slotting_scene`, which shows the slot within each position)
is written there as an SVG and its file name is the step's `image` parameter.

Each step loads the labware onto the handler and, with `bench`, returns it there. The step ID is
`id_prefix_configuration_layout`.
"""
function CHESSProtocols.pourcast_steps(p::Pourfecto.Pourcast, roles::AbstractDict; id_prefix::AbstractString = "pour",
                                       bench::Union{Nothing,AbstractString} = "bench", packing_method::Function = Pourfecto.packing_greedy,
                                       image_dir::Union{Nothing,AbstractString} = nothing)
    role_of = IdDict{Any,String}(v => String(k) for (k, v) in roles)
    rolename(l) = get(role_of, l, nothing)
    sources, targets = Pourfecto.source_labware(p), Pourfecto.target_labware(p)
    for l in vcat(sources, targets)
        isnothing(rolename(l)) && throw(CHESSProtocols.StepError("the labware \"$(CHESSCore.name(l))\" of the pourcast is not one of the roles"))
    end
    cons = Pourfecto.configs(p)
    reqs = Pourfecto.slotting_requirements(p)
    V = Pourfecto.transfers_by_config(p)
    S = Pourfecto.source_stocks(p)
    src_wells = vcat(Pourfecto.well_names.(sources)...)
    tgt_wells = vcat(Pourfecto.well_names.(targets)...)
    src_idx, tgt_idx = Pourfecto.labware_indices(p)
    steps = CHESSProtocols.Step[]
    for (c, cfg) in enumerate(cons)
        pairs = Tuple{Pourfecto.Labware,Pourfecto.Labware}[(sources[i], targets[j]) for i in eachindex(sources), j in eachindex(targets) if reqs[c][i, j]]
        isempty(pairs) && continue
        cname = String(nameof(Pourfecto.get_config_type(cfg)))
        k = CHESSCore.product(cfg)
        handler = nothing
        if !isnothing(k)
            hits = [r for (r, l) in roles if l isa Labware && CHESSCore.product(l).name == k.name]
            length(hits) == 1 || throw(CHESSProtocols.StepError("configuration $cname needs exactly one role of product $(k.name), found $(length(hits))"))
            handler = only(hits)
        end
        layouts = packing_method(pairs, cfg)
        assigned = falses(size(V[c]))
        deck_names = [d.name for d in vec(Pourfecto.deck(cfg))]
        for (n, layout) in enumerate(layouts)
            placed = filter(l -> l in sources || l in targets, collect(keys(layout)))   # not the fixtures of the deck, such as the Nimbus waste tube
            ss = filter(l -> l in sources, placed); ts = filter(l -> l in targets, placed)
            transfers = Dict{String,Any}[]
            for l in ts, t in tgt_idx[l], m in ss, s in src_idx[m]
                (assigned[s, t] || V[c][s, t] <= 0) && continue
                assigned[s, t] = true
                q = round(V[c][s, t]; sigdigits = 6) * Pourfecto.amount_unit(S[s])
                push!(transfers, Dict{String,Any}("source" => CHESSProtocols.locref_string(CHESSProtocols.LocRef(rolename(m), [src_wells[s][2]])),
                                                  "destination" => CHESSProtocols.locref_string(CHESSProtocols.LocRef(rolename(l), [tgt_wells[t][2]])),
                                                  "quantity" => CHESSProtocols.quantity_string(q)))
            end
            isempty(transfers) && continue
            loading = Dict{String,Any}[]
            for l in sort!(collect(placed); by = l -> rolename(l))
                pos, _ = layout[l]
                parent = if isnothing(handler)
                    nothing
                else
                    idx = findfirst(==(pos.name), deck_names)
                    isnothing(idx) && throw(CHESSProtocols.StepError("deck position \"$(pos.name)\" is not on the $cname deck"))
                    open_slots = count(s -> !s.fused, CHESSCore.slots(CHESSCore.product(roles[handler])))
                    idx <= open_slots || throw(CHESSProtocols.StepError("$handler has no slot for deck position \"$(pos.name)\""))
                    CHESSProtocols.locref_string(CHESSProtocols.LocRef(handler, String[]))
                end
                isnothing(parent) && continue
                it = Dict{String,Any}("child" => rolename(l), "parent" => parent)
                isnothing(bench) || (it["return_to"] = bench)
                push!(loading, it)
            end
            ps = Dict{String,Any}("name" => string(cname, length(layouts) > 1 ? string(" layout ", n) : ""),
                                  "program" => string("pourfecto ", lowercase(cname), " layout ", n, " of ", length(layouts)),
                                  "transfers" => transfers)
            if !isnothing(image_dir)
                mkpath(image_dir)
                file = string(id_prefix, "_", lowercase(cname), "_", n, "_deck.svg")
                Pourfecto.CHESSRendering.write_svg(joinpath(image_dir, file), Pourfecto.slotting_scene(Pourfecto.deck(cfg), Pourfecto.SlottingDict(l => layout[l] for l in placed)))
                ps["image"] = file
            end
            isnothing(handler) || (ps["handler"] = handler)
            isempty(loading) || (ps["loading"] = loading)
            push!(steps, CHESSProtocols.Step(string(id_prefix, "_", lowercase(cname), "_", n), "pourcast", 1, ps))
        end
    end
    return steps
end

end
