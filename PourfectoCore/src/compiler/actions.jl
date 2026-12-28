# The action list: what a compiler produces instead of writing files directly. A writer turns the
# list into the instrument format. See "Writing a compiler with an action list" in Pourfecto/docs/src/manual/instruments.md.

"""
    ACTION_KINDS

The kinds of row an action list holds: `:aspirate`, `:dispense`, `:flush`, `:tip_change` and `:wash`.
"""
const ACTION_KINDS = (:aspirate,:dispense,:flush,:tip_change,:wash)

const ACTION_COLUMNS = [:step,:kind,:channel,:labware,:well,:volume]

"""
    action_list() -> DataFrame

An empty action list. A compiler fills it with [`push_action!`](@ref) and returns it; the shared
checks and cost summary read it, and a writer turns it into the instrument's file format.

An action list is a flat table, one row per action, with the columns

| column | content |
|---|---|
| `step` | rows with the same step happen at the same time; a writer reorders rows as its format needs |
| `kind` | one of [`ACTION_KINDS`](@ref) |
| `channel` | the channel that acts, counted from 1 |
| `labware` | name of the labware (`CHESSCore.name`), or `missing` |
| `well` | well name within the labware, or `missing` |
| `volume` | µL, `0` for kinds without a volume |

An aspirate and a dispense carry a location and a positive volume. A tip change, a wash and a flush
carry no location: a flush discards the content of the channel in place. A blowout to waste is a
dispense into the reserved waste labware, which the check does not count as delivery. A writer
receives the slotting and looks up the deck position and any vendor names of a labware.
"""
action_list() = DataFrame(step=Int[],kind=Symbol[],channel=Int[],
    labware=Union{String,Missing}[],well=Union{String,Missing}[],volume=Float64[])

"""
    push_action!(actions::DataFrame, step::Integer, kind::Symbol, channel::Integer;
                 labware=missing, well=missing, volume=0) -> DataFrame

Append one row to an [`action_list`](@ref) and return it. Throws an `ArgumentError` if the row is not
well formed: an unknown `kind`, a non-positive `step` or `channel`, an aspirate or dispense without a
location or without a positive volume, or a tip change, wash or flush with a location or a volume.
"""
function push_action!(actions::DataFrame,step::Integer,kind::Symbol,channel::Integer;labware=missing,well=missing,volume::Real=0)
    kind in ACTION_KINDS || throw(ArgumentError("unknown action kind :$kind; kinds are $(join(ACTION_KINDS,", "))"))
    step >= 1 || throw(ArgumentError("step must be at least 1, got $step"))
    channel >= 1 || throw(ArgumentError("channel must be at least 1, got $channel"))
    if kind in (:aspirate,:dispense)
        (ismissing(labware) || ismissing(well)) && throw(ArgumentError("an $kind needs a labware and a well"))
        volume > 0 || throw(ArgumentError("an $kind needs a positive volume, got $volume"))
    else
        (ismissing(labware) && ismissing(well)) || throw(ArgumentError("a $kind has no location"))
        volume == 0 || throw(ArgumentError("a $kind has no volume"))
    end
    push!(actions,(step=Int(step),kind=kind,channel=Int(channel),
        labware=ismissing(labware) ? missing : String(labware),well=ismissing(well) ? missing : String(well),volume=Float64(volume)))
    return actions
end

"""
    validate_actions(actions::DataFrame) -> DataFrame

Check that a table has the columns of an [`action_list`](@ref) and that every row is well formed (see
[`push_action!`](@ref)). Returns `actions`, so a hand-built table can be passed through it. Throws an
`ArgumentError` naming the first bad row.
"""
function validate_actions(actions::DataFrame)
    missing_cols = setdiff(string.(ACTION_COLUMNS),names(actions))
    isempty(missing_cols) || throw(ArgumentError("an action list needs the columns $(join(ACTION_COLUMNS,", ")); missing $(join(missing_cols,", "))"))
    scratch = action_list()
    for (i,r) in enumerate(eachrow(actions))
        try
            push_action!(scratch,r.step,r.kind,r.channel;labware=r.labware,well=r.well,volume=r.volume)
        catch e
            e isa ArgumentError || rethrow()
            throw(ArgumentError("action list row $i: $(e.msg)"))
        end
    end
    return actions
end
