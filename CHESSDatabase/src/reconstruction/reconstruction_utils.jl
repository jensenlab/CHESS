
"""
    get_location_info(id::Integer;sequence_id=nothing,time=Dates.now()) -> (name, constructor)

Look up location `id` in the database. Returns its name (as renamed by `rename!`, as of `sequence_id` and `time`; the latest name by default) and a function `constructor(id, name)` that
builds a bare location of the right type (no parent, children, or contents yet). Throws an error if `id` is not in
the database.
"""
function get_location_info(id::Integer;sequence_id::Union{Integer,Nothing}=nothing,time::DateTime=Dates.now())
    loc_info=query_db("SELECT * FROM Locations WHERE ID =?",(id,))
    if nrow(loc_info) == 0
        error("location id not found")
    end
    out=loc_info[1,:]
    name=string(out["Name"])
    # a renamed location has the name in force at `sequence_id` (default: now); most locations have no rename
    if nrow(query_db("SELECT 1 FROM Names WHERE LocationID = ? LIMIT 1",(id,))) > 0
        name=location_name(id,something(sequence_id,get_last_sequence_id()),time)
    end
    constructor(location_id,nm)=_location_from_row(out,location_id,nm)
    return name, constructor
end


"""
    location_reconstruction_index

Default (empty) value for `reconstruct_contents`'s `loc_index` accumulator: a map from `LocationID`
to every `(SequenceID, Location)` snapshot recorded for it during a single reconstruction pass.

This used to be a single `DataFrame` scanned in full (`filter` + `sort`) on every lookup via
`find_most_recent_location` -- correct, but with a reconstruction touching N locations across the
replay, that meant up to 2N linear scans of a structure that itself grows to ~2N rows, i.e. O(N²)
total work. A well fed by a heavily-reused hub location (thousands of transfers touch that hub over
a lab's lifetime) turned this into the dominant cost of reconstruction -- see the reconstruction
scaling benchmark's REPORT.md for the measurement (99.8% of wall time in this bookkeeping, only 0.2%
in the SQL query that finds the transfers in the first place). Keying by `LocationID` up front makes
each lookup scan only that *one* location's own (typically small) history instead of everything ever
touched in the whole reconstruction.

**Invariant: each location's entry vector is always in non-decreasing `SequenceID` order.**
`find_most_recent_location` relies on this invariant to binary-search each location's vector instead of
scanning it -- see its docstring. `push_location!` keeps the invariant itself: an entry older than the last one
(a bootstrap of a location at an earlier sequence point, made by a recursive `reconstruct_contents` after the caller
had already recorded a stub for it at its own foot) is inserted at its place, after the entries with the same
`SequenceID`. The usual case, an entry not older than the last, is a plain append.
"""
const location_reconstruction_index=Dict{Integer,Vector{Tuple{Integer,Location}}}()

"""
    push_location!(index, location_id, sequence_id, loc)

Record a `(sequence_id, loc)` snapshot for `location_id` in a `loc_index` accumulator (see
[`location_reconstruction_index`](@ref)). The `push!(all_locs, (id, seq, loc))` counterpart from the
old `DataFrame`-based accumulator.
"""
function push_location!(index::Dict{<:Integer,<:Vector},location_id::Integer,sequence_id::Integer,loc::Location)
    entries = get!(() -> Tuple{Integer,Location}[], index, location_id)
    if isempty(entries) || entries[end][1] <= sequence_id
        push!(entries, (sequence_id, loc))
    else # keep the entries sorted: find_most_recent_location binary-searches them
        insert!(entries, searchsortedlast(entries, (sequence_id, nothing); by=first) + 1, (sequence_id, loc))
    end
    return nothing
end

"""
    find_most_recent_location(index, location_id)

Return the most recently pushed `Location` for `location_id` in a `loc_index` accumulator (see
[`location_reconstruction_index`](@ref)), or `nothing` if it has no entries. Relies on that type's
documented sortedness invariant: since entries are always appended in non-decreasing `SequenceID`
order, the most recent one is simply the last one -- O(1), no scan needed.
"""
function find_most_recent_location(index::Dict{<:Integer,<:Vector},location_id::Integer)
    haskey(index,location_id) || return nothing
    entries = index[location_id]
    isempty(entries) && return nothing
    return entries[end][2]
end

"""
    find_most_recent_location(index, location_id, sequence_id)

Return the most recently pushed `Location` for `location_id` with `SequenceID <= sequence_id`, or
`nothing` if none qualifies. Relies on the same sortedness invariant as the 2-arg method: since
entries are always appended in non-decreasing `SequenceID` order, a binary search
(`searchsortedlast`) finds the rightmost qualifying entry in O(log k) instead of a linear scan. Ties
(more than one entry at the same `sequence_id`) resolve to the last one pushed, matching the
insertion-order tie-breaking a linear max-scan would produce.
"""
function find_most_recent_location(index::Dict{<:Integer,<:Vector},location_id::Integer,sequence_id::Integer)
    haskey(index,location_id) || return nothing
    entries = index[location_id]
    idx = searchsortedlast(entries, (sequence_id, nothing); by=first)
    idx == 0 && return nothing
    return entries[idx][2]
end

# Event sources for the "last write wins" reconstructions (parent/children, attributes, lock,
# activity): each unions an operation table with its observation table, so an observation replays
# exactly like the operation it declares the outcome of. Observed attributes that only confirmed an
# inherited value (IsInherited = 1) never become own attributes, so they're left out.
# a movement or observed parent with the slot and placement it records (all `NULL` outside a labware slot)
const movement_events = "(SELECT LedgerID,Parent,Child,Slot,AnchorRow,AnchorCol,Rotation,StackEnd FROM Movements UNION ALL SELECT LedgerID,Parent,Child,Slot,AnchorRow,AnchorCol,Rotation,StackEnd FROM ObservedParents)"
const transfer_events = "(SELECT LedgerID,Source,Destination,Quantity,Unit,Aseptic,ComponentClass FROM Transfers UNION ALL SELECT LedgerID,Source,NULL AS Destination,Quantity,Unit,Aseptic,ComponentClass FROM Discards)"
const attribute_events = "(SELECT LedgerID,LocationID,Attribute,Value,Unit FROM EnvironmentAttributes UNION ALL SELECT LedgerID,LocationID,Attribute,Value,Unit FROM ObservedAttributes WHERE IsInherited = 0)"
const lock_events = "(SELECT LedgerID,LocationID,IsLocked FROM Locks UNION ALL SELECT LedgerID,LocationID,IsLocked FROM ObservedLocks)"
const activity_events = "(SELECT LedgerID,LocationID,IsActive FROM Activity UNION ALL SELECT LedgerID,LocationID,IsActive FROM ObservedActivity)"

"""
    find_most_recent_entry(index, location_id, sequence_id)

Like [`find_most_recent_location`](@ref), but return the `(SequenceID, Location)` entry itself, so a
caller can tell what sequence point the found state reflects.
"""
function find_most_recent_entry(index::Dict{<:Integer,<:Vector},location_id::Integer,sequence_id::Integer)
    haskey(index,location_id) || return nothing
    entries = index[location_id]
    idx = searchsortedlast(entries, (sequence_id, nothing); by=first)
    idx == 0 && return nothing
    return entries[idx]
end
