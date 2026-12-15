# The precision a plan can be expected to deliver, from the reported dispense precision of each instrument's piston.

# The volume piston of `config` that dispenses a route of `volume` µL: the smallest piston whose dispense maximum
# covers it, or the largest piston when none does. `nothing` for an instrument with no volume piston.
function precision_piston(config::Configuration,volume::Real)
    candidates = [p for p in pistons(head(config)) if piston_dimension(p) == :volume]
    isempty(candidates) && return nothing
    maxima = [ustrip(u"µL",p.disp[2]) for p in candidates]
    fits = findall(>=(volume),maxima)
    return isempty(fits) ? candidates[argmax(maxima)] : candidates[fits[argmin(maxima[fits])]]
end

"""
    precision_report(pc::Pourcast; by::Symbol=:route, z::Real=1.96) -> DataFrame

The uncertainty in the volumes a plan delivers, from the reported dispense precision of each instrument's piston
(see [`Precision`](@ref)). `z` is the multiplier of the standard deviation that gives the interval: 1.96 for a 95%
interval, 1.645 for 90% and 2.576 for 99%, assuming normally distributed errors.

A planned operation larger than the instrument's effective capacity ([`effective_capacity`](@ref)) is dispensed as
`ceil(volume / capacity)` equal dispenses. The errors of separate dispenses are taken as independent, so the variances
add. The report describes random error only; it does not include systematic bias, and it uses the reported CV of one
dispense at the dispense's own volume. A route whose instrument has no precision data, or whose per-dispense volume is
below the piston's minimum, has a missing CV and interval, and the interval of anything that includes it is missing too.

`by` selects the rows:

- `:route` one row per source well, target well and instrument: `volume_ul`, `dispenses`, `dispense_volume_ul`, `cv`
  (of one dispense), `sd_ul`, `half_width_ul` (`z * sd_ul`), `relative_half_width` (`half_width_ul / volume_ul`) and
  `below_minimum`.
- `:well` one row per target well: the total volume and the interval of everything delivered into it.
- `:instrument` one row per instrument, summarizing its target wells: `wells`, `dispenses`, `volume_ul` and the median
  and largest `relative_half_width`.
"""
function precision_report(pc::Pourcast;by::Symbol=:route,z::Real=1.96)
    by in (:route,:well,:instrument) || throw(ArgumentError("by must be :route, :well or :instrument, got :$by"))
    z > 0 || throw(ArgumentError("z must be positive, got $z"))
    cons = configs(pc)
    trfs = transfers_by_config(pc)
    src = vcat(labware_well_names.(source_labware(pc))...)
    tgt = vcat(labware_well_names.(target_labware(pc))...)

    rows = NamedTuple[]
    for c in eachindex(cons)
        config = cons[c]
        instrument = String(last(split(CHESSCore.name(config),".")))
        for j in axes(trfs[c],2), i in axes(trfs[c],1)
            v = trfs[c][i,j]
            v > 0 || continue
            piston = precision_piston(config,v)
            n = 1
            cv = sd = missing
            below = false
            if piston !== nothing
                capacity = min(ustrip(u"µL",piston.disp[2]) - compiler_reserve(get_config_type(config)),compiler_shot_limit(config))
                n = max(1,ceil(Int,v / capacity))
                shot = v / n
                below = shot < ustrip(u"µL",piston.disp[1])
                if !ismissing(piston.precision) && !below
                    cv = precision_cv(piston.precision,shot)
                    sd = sqrt(n) * cv * shot
                end
            end
            half = ismissing(sd) ? missing : z * sd
            push!(rows,(instrument=instrument,source_labware=src.labware[i],source_well=src.well[i],target_labware=tgt.labware[j],target_well=tgt.well[j],
                volume_ul=v,dispenses=n,dispense_volume_ul=v/n,cv=cv,sd_ul=sd,half_width_ul=half,
                relative_half_width=ismissing(half) ? missing : half / v,below_minimum=below))
        end
    end
    routes = isempty(rows) ? DataFrame(instrument=String[],source_labware=String[],source_well=String[],target_labware=String[],target_well=String[],
        volume_ul=Float64[],dispenses=Int[],dispense_volume_ul=Float64[],cv=Union{Missing,Float64}[],sd_ul=Union{Missing,Float64}[],
        half_width_ul=Union{Missing,Float64}[],relative_half_width=Union{Missing,Float64}[],below_minimum=Bool[]) : DataFrame(rows)
    by == :route && return routes

    # variances of independent dispenses add; a missing one makes the sum missing
    function combine(group,keys)
        sds = group.sd_ul
        total = sum(group.volume_ul)
        sd = any(ismissing,sds) ? missing : sqrt(sum(abs2,sds))
        half = ismissing(sd) ? missing : z * sd
        return (;keys...,volume_ul=total,dispenses=sum(group.dispenses),sd_ul=sd,half_width_ul=half,
            relative_half_width=ismissing(half) ? missing : half / total)
    end
    if by == :well
        grouped = groupby(routes,[:target_labware,:target_well])
        return DataFrame([combine(g,(target_labware=k.target_labware,target_well=k.target_well)) for (k,g) in pairs(grouped)])
    end
    # :instrument -- per instrument, the interval of each target well from that instrument's dispenses, then summarized
    out = NamedTuple[]
    for (ik,ig) in pairs(groupby(routes,:instrument))
        wells = [combine(g,(;)) for (_,g) in pairs(groupby(ig,[:target_labware,:target_well]))]
        rel = [w.relative_half_width for w in wells]
        known = collect(skipmissing(rel))
        complete = length(known) == length(rel)
        push!(out,(instrument=ik.instrument,wells=length(wells),dispenses=sum(w.dispenses for w in wells),volume_ul=sum(w.volume_ul for w in wells),
            median_relative_half_width=complete && !isempty(known) ? sort(known)[cld(length(known),2)] : missing,
            max_relative_half_width=complete && !isempty(known) ? maximum(known) : missing))
    end
    return isempty(out) ? DataFrame(instrument=String[],wells=Int[],dispenses=Int[],volume_ul=Float64[],median_relative_half_width=Union{Missing,Float64}[],max_relative_half_width=Union{Missing,Float64}[]) : DataFrame(out)
end
