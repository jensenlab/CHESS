# The cost summary of an action list and the compile total. See "Writing a compiler with an action list" in Pourfecto/docs/src/manual/instruments.md.

# Settings of a configuration that give a time (seconds, per step) or a price (per channel).
const COST_TIME_SETTINGS = ["tip_change_time","wash_time","aspirate_time","dispense_time"]
const COST_PRICE_SETTINGS = ["tip_price","wash_price"]

"""
    cost_summary(actions::DataFrame, config::Configuration) -> NamedTuple

Count what an [`action_list`](@ref) uses: `tips` (tip changes), `washes`, `flushes`, `aspirations` and
`dispense_steps` (steps with at least one dispense). Consumables count per channel and time counts per
step, so eight tips changed in one step are eight tips and the time of one change.

When the settings of `config` carry a time or a price per count, the summary also totals them.
`time` (seconds) adds, for each of the settings `"tip_change_time"`, `"wash_time"`, `"aspirate_time"` and
`"dispense_time"` that is present, its value times the number of steps with a tip change, a wash, an
aspirate or a dispense. `price` adds `"tip_price"` times `tips` and `"wash_price"` times `washes`.
A total is `missing` when no setting for it is present. The time does not include travel distance.
"""
function cost_summary(actions::DataFrame,config::Configuration)
    validate_actions(actions)
    steps_with(kind) = length(unique(actions.step[actions.kind .== kind]))
    tips = count(==(:tip_change),actions.kind)
    washes = count(==(:wash),actions.kind)
    cfg = settings(config)
    time_terms = [("tip_change_time",steps_with(:tip_change)),("wash_time",steps_with(:wash)),
                  ("aspirate_time",steps_with(:aspirate)),("dispense_time",steps_with(:dispense))]
    price_terms = [("tip_price",tips),("wash_price",washes)]
    total(terms) = any(t -> haskey(cfg,t[1]),terms) ? sum(Float64(cfg[k]) * n for (k,n) in terms if haskey(cfg,k)) : missing
    return (tips=tips,washes=washes,flushes=count(==(:flush),actions.kind),aspirations=count(==(:aspirate),actions.kind),
            dispense_steps=steps_with(:dispense),time=total(time_terms),price=total(price_terms))
end

# Labware an operator loads by hand: everything slotted except the fixtures a configuration reserves.
function manual_loads(slotting::SlottingDict,config::Configuration)
    fixtures = [r.labware for r in reserved(config)]
    return count(l -> !(l in fixtures),keys(slotting))
end

const PROTOCOL_COST_COLUMNS = [:tips,:washes,:flushes,:aspirations,:dispense_steps,:time,:price]

"""
    compile_total(protocols::DataFrame) -> DataFrame

One report for a whole compile. `protocols` has one row per compiled protocol with the columns
`instrument`, `manual_loads` and the counts of [`cost_summary`](@ref) (`missing` for a protocol whose
compiler does not produce an action list). The result has one row per instrument: the number of
`protocols`, the `manual_loads` and the counts summed. A count is `missing` when no protocol of the
instrument reports it.
"""
function compile_total(protocols::DataFrame)
    isempty(protocols) && return DataFrame(instrument=String[],protocols=Int[],manual_loads=Int[])
    out = combine(groupby(protocols,:instrument),nrow => :protocols,:manual_loads => sum => :manual_loads,
        [c => (x -> all(ismissing,x) ? missing : sum(skipmissing(x))) => c for c in PROTOCOL_COST_COLUMNS]...)
    return out
end
