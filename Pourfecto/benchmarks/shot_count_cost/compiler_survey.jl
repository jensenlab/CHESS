# Does each instrument's compiler repeat shots when a transfer exceeds the channel limit? (see README.md)
#
# Usage (from the CHESS repo root):
#   julia --project=Pourfecto Pourfecto/benchmarks/shot_count_cost/compiler_survey.jl [results_csv]
#
# For every registered configuration (plus the 200 uL pipette built in generate_instances.jl), asks for one
# transfer of about 2.5x the configuration's largest dispense into a target that can hold it, schedules it with
# Gurobi, compiles it with PourfectoCore.compile, and reads back what the compiler wrote. A configuration whose
# registered limits make that impossible with any tried labware is reported as not testable, with the reason.

using Pourfecto, CHESSCore, CSV, DataFrames, Unitful, Gurobi

include(joinpath(@__DIR__, "generate_instances.jl"))

const REAGENT = string_to_component("surveydye", Liquid)

# (source kind, target kind, target capacity in uL), tried in order; the first the configuration accepts is used
const LABWARE_CANDIDATES = [
    (:Conical50, :Conical50, 50_000.0),
    (:DeepReservoir, :DeepReservoir, 150_000.0),
    (:DeepReservoir, :DeepWP96, 2_000.0),
    (:DeepReservoir, :WP96, 360.0),
    (:DeepReservoir, :WP384, 80.0),
]

volume_limit(config) = maximum(ustrip(u"µL", p.disp[2]) for p in pistons(head(config)) if PourfectoCore.piston_dimension(p) == :volume)

function read_outputs(dir)
    csv_actions = Dict("Aspirate" => 0, "Dispense" => 0, "Blowout" => 0)
    table_rows = 0
    files = String[]
    max_disp = 0.0
    max_token = 0.0
    for (root, _, fs) in walkdir(dir), f in fs
        endswith(f, ".png") && continue
        f == "pourcast.json" && continue
        f == "loading_table.csv" && continue
        push!(files, f)
        path = joinpath(root, f)
        if endswith(f, ".csv")
            df = CSV.read(path, DataFrame)
            if f == "transfer_table.csv"
                table_rows += nrow(df)
                nrow(df) > 0 && (max_disp = max(max_disp, maximum(df.volume)))
            elseif "Action" in names(df)
                for a in keys(csv_actions)
                    csv_actions[a] += count(==(a), df.Action)
                end
                v = df[df.Action .== "Dispense", "Volume (uL)"]
                isempty(v) || (max_disp = max(max_disp, maximum(v)))
            end
        elseif endswith(f, ".txt")
            for line in eachline(path), tok in split(line, '\t')
                x = tryparse(Float64, strip(tok))
                isnothing(x) || (max_token = max(max_token, x))
            end
        end
    end
    return (aspirate=csv_actions["Aspirate"], dispense=csv_actions["Dispense"], table_rows=table_rows,
            files=join(unique(files), ";"), max_dispensed=max_disp, max_number_in_text_files=max_token)
end

function survey_one(label, config)
    limit = volume_limit(config)
    for (skind, tkind, tcap) in LABWARE_CANDIDATES
        volume = min(2.5 * limit, 0.9 * tcap)
        volume > limit * 1.2 || continue # the target cannot hold more than one shot, nothing to repeat
        try
            src = build_location(CHESSCore.lookup_product(String(skind)), "survey_src")
            deposit!(wells(src)[1], (skind === :Conical50 ? 45_000.0 : 100_000.0) * u"µL" * REAGENT) # nearly full source well
            tgt = build_location(CHESSCore.lookup_product(String(tkind)), "survey_tgt")
            deposit!(wells(tgt)[1], volume * u"µL" * REAGENT)
            pc = pourfecto(Labware[src], Labware[tgt], [config]; optimizer=Gurobi.Optimizer, quiet=true)
            dir = mktempdir()
            PourfectoCore.compile(dir, pc)
            out = read_outputs(dir)
            rm(dir; recursive=true, force=true)
            needed = ceil(Int, volume / limit - 1e-9)
            return (config=label, tested=true, source_kind=skind, target_kind=tkind, requested_uL=volume, max_dispense_uL=limit,
                    shots_needed=needed, compiled_aspirate=out.aspirate, compiled_dispense=out.dispense, compiled_table_rows=out.table_rows,
                    max_dispensed_uL=out.max_dispensed, max_number_in_text_files=out.max_number_in_text_files, files=out.files, note="")
        catch e
            last_error = first(replace(sprint(showerror, e), '\n' => ' '), 140)
            if (skind, tkind, tcap) == last(LABWARE_CANDIDATES)
                return (config=label, tested=false, source_kind=:none, target_kind=:none, requested_uL=NaN, max_dispense_uL=limit,
                        shots_needed=0, compiled_aspirate=-1, compiled_dispense=-1, compiled_table_rows=-1, max_dispensed_uL=NaN,
                        max_number_in_text_files=NaN, files="", note="no tried labware accepted the request; last error: $last_error")
            end
        end
    end
    return (config=label, tested=false, source_kind=:none, target_kind=:none, requested_uL=NaN, max_dispense_uL=limit,
            shots_needed=0, compiled_aspirate=-1, compiled_dispense=-1, compiled_table_rows=-1, max_dispensed_uL=NaN,
            max_number_in_text_files=NaN, files="", note="no tried target holds more than one shot of this configuration")
end

function main()
    out_csv = length(ARGS) >= 1 ? ARGS[1] : joinpath(@__DIR__, "results", "compiler_survey.csv")
    mkpath(dirname(out_csv))
    entries = Pair{String,Any}[name => configurations[name] for name in sort(collect(keys(configurations)))]
    push!(entries, "p200 (true 200 uL head)" => BENCH_P200)
    rows = NamedTuple[]
    for (label, cfg) in entries
        label == "human" && continue # the human instrument has no per-shot limit below its measuring range
        r = survey_one(label, cfg)
        println("$(r.config): tested=$(r.tested) requested=$(r.requested_uL) limit=$(r.max_dispense_uL) needed=$(r.shots_needed) " *
                "asp/disp/rows=$(r.compiled_aspirate)/$(r.compiled_dispense)/$(r.compiled_table_rows) max=$(r.max_dispensed_uL) $(r.note)")
        push!(rows, r)
    end
    CSV.write(out_csv, DataFrame(rows))
    println("wrote ", relpath(out_csv))
end

main()
