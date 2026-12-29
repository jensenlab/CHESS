# Compiled Nimbus dispenses with each well pair counted once. `compile` hands protocol p every transfer between the
# labware slotted in p, so a pair whose source and target are slotted in several protocols is dispensed in each of
# them. This script rebuilds the protocols as compile does, counts the Dispense rows of every protocol as compiled
# (what compile writes) and again with each pair kept only in the first protocol that holds it.
#
# Usage (from the CHESS repo root):
#   julia --project=Pourfecto Pourfecto/benchmarks/min_shots_check/compiled_once.jl [vessels] [objective]

using Pourfecto, CHESSCore, CSV, DataFrames, JuMP, Unitful
import PourfectoCore: convert_design, batch_design

include(joinpath(@__DIR__, "..", "shot_count_scale", "generate_instances.jl"))
include(joinpath(@__DIR__, "..", "shot_count_cost", "shot_model.jl"))

function main()
    n = length(ARGS) >= 1 ? parse(Int, ARGS[1]) : 50
    objective = length(ARGS) >= 2 ? ARGS[2] : "min_shots"
    inst = build_large_vessel_instance(n)
    r = schedule_timed(inst, [objective]; solver="Gurobi", timelimit=300)
    pc = r.pc
    sources = PourfectoCore.source_labware(pc)
    targets = PourfectoCore.target_labware(pc)
    config = PourfectoCore.configs(pc)[1]
    reqs = PourfectoCore.slotting_requirements(pc)
    trf = PourfectoCore.transfers_by_config(pc)[1]
    pairs = [(sources[i], targets[j]) for i in eachindex(sources) for j in eachindex(targets) if reqs[1][i, j]]
    dicts = PourfectoCore.packing_greedy(pairs, config)
    src_idx, tgt_idx = PourfectoCore.labware_indices(pc)
    kappa = PourfectoCore.effective_capacity(first(PourfectoCore.compute_flow_nodes(PourfectoCore.DispNode, [config], targets)))

    seen = falses(size(trf))
    as_compiled = once = 0
    for p in eachindex(dicts)
        slotted = collect(keys(dicts[p]))
        ps = filter(x -> x in sources, slotted)
        pt = filter(x -> x in targets, slotted)
        si = vcat(map(x -> src_idx[x], ps)...)
        ti = vcat(map(x -> tgt_idx[x], pt)...)
        full = trf[si, ti]
        masked = copy(full)
        masked[seen[si, ti]] .= 0.0
        seen[si, ti] .= true
        sl = PourfectoCore.place_labware(dicts[p], DataFrame(full, :auto), ps, pt, config)
        for (design, tag) in ((full, :compiled), (masked, :once))
            sum(design) > 0 || continue
            df = convert_design(DataFrame(design, :auto), ps, pt, sl, config)
            disp = count(==("Dispense"), batch_design(df, config).Action)
            tag == :compiled ? (as_compiled += disp) : (once += disp)
        end
    end
    planned = sum(ceil(Int, v / kappa - 1e-6) for v in trf if v > 0.049)
    pairs_total = count(>(0.049), trf)
    println("vessels $n, objective $objective: pairs $pairs_total, protocols $(length(dicts))")
    println("planned shots (sum of ceil(V/kappa) over pairs): $planned")
    println("dispenses as compile writes them:               $as_compiled")
    println("dispenses with each pair kept once:             $once")
    println("pairs dispensed in more than one protocol:      $(count((trf .> 0.049) .& (sum_cover(dicts, sources, targets, src_idx, tgt_idx, size(trf)) .> 1)))")
end

function sum_cover(dicts, sources, targets, src_idx, tgt_idx, sz)
    cover = zeros(Int, sz)
    for d in dicts
        slotted = collect(keys(d))
        si = vcat(map(x -> src_idx[x], filter(x -> x in sources, slotted))...)
        ti = vcat(map(x -> tgt_idx[x], filter(x -> x in targets, slotted))...)
        cover[si, ti] .+= 1
    end
    return cover
end

main()
