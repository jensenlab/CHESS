# How an instrument turns a design into a protocol through an action list. See "Writing a compiler with an action list" in Pourfecto/docs/src/manual/instruments.md.

"""
    plan_actions(design, sources, targets, config, slotting; kwargs...) -> Union{Nothing,DataFrame}

The planner of an instrument: turns `design` (source wells by target wells, in µL) into an
[`action_list`](@ref). An instrument package adds a method for its configuration type and a matching
[`write_actions`](@ref); [`compile`](@ref) then checks the list ([`check_actions`](@ref)), reports its cost
([`cost_summary`](@ref)) and passes it to the writer. A method must accept `kwargs...`, which carry the
keyword arguments given to `pourfecto` and `compile`.

The default method returns `nothing`: the instrument has no planner, and [`write_instrument_files`](@ref)
writes the files itself.
"""
plan_actions(design,sources,targets,config::Configuration,slotting::SlottingDict;kwargs...) = nothing

"""
    write_actions(directory, actions, sources, targets, config, slotting; kwargs...)

The writer of an instrument: turns an [`action_list`](@ref) produced by [`plan_actions`](@ref) into the
files of the instrument, in `directory`. `slotting` gives the deck position of each labware. Rows with
the same `step` happen at the same time; the writer reorders rows as its format needs. The default
method writes the list as `action_list.csv`.
"""
function write_actions(directory::AbstractString,actions::DataFrame,sources,targets,config::Configuration,slotting::SlottingDict;kwargs...)
    CSV.write(joinpath(directory,"action_list.csv"),actions)
    return nothing
end

# An instrument with a planner is planned, checked and written; any other writes its own files.
# Returns the action list, or nothing.
function write_protocol(directory::AbstractString,design::DataFrame,sources::Vector{<:Labware},targets::Vector{<:Labware},config::Configuration,slotting::SlottingDict;kwargs...)
    actions = plan_actions(design,sources,targets,config,slotting;kwargs...)
    if isnothing(actions)
        write_instrument_files(directory,design,sources,targets,config,slotting;kwargs...)
        return nothing
    end
    check_actions(actions,design,sources,targets,config)
    write_actions(directory,actions,sources,targets,config,slotting;kwargs...)
    return actions
end

# The row a protocol adds to the compile total.
function protocol_report_row(actions::Union{Nothing,DataFrame},config::Configuration,slotting::SlottingDict)
    cost = isnothing(actions) ? NamedTuple{Tuple(PROTOCOL_COST_COLUMNS)}(ntuple(_ -> missing,length(PROTOCOL_COST_COLUMNS))) : cost_summary(actions,config)
    return (instrument=string(nameof(get_config_type(config))),manual_loads=manual_loads(slotting,config),cost...)
end

function write_compile_total(directory::AbstractString,protocol_rows::Vector)
    isempty(protocol_rows) && return nothing
    total = compile_total(DataFrame(protocol_rows))
    CSV.write(joinpath(directory,"compile_total.csv"),total)
    return total
end
