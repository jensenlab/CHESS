# The sterile flag of a well is replayed by `reconstruct_contents`, which carries it through the transfers that move
# the contents (see `_reconstruct_contents_index`). This file holds the two pieces that replay adds for it: the
# observations of the flag, and the aseptic flag of a transfer row.

# whether a transfer or discard row of a closure is aseptic; rows made before the column existed are
_is_aseptic(row) = !hasproperty(row,:Aseptic) || ismissing(row.Aseptic) || row.Aseptic != 0

"""
    get_sterility_observations(locs::Vector{<:Integer},starting::Integer=0,ending::Integer=get_last_sequence_id(),time::DateTime=Dates.now())

Every sterility observation on `locs` between `starting` and `ending` sequence points, ordered by `SequenceID`
(observations of one slot in the order they were recorded). The columns are `LedgerID`, `SequenceID`, `LocationID` and
`IsSterile`. With `encumbrances=true` the planned sterility observations ([`encumber`](@ref) with `observe!` and `:sterile`) of the
protocols enforced as of `enforced_through` follow the recorded ones, with `LedgerID` `0` and the `SequenceID` the planned transfers take.
"""
function get_sterility_observations(locs::Vector{<:Integer},starting::Integer=0,ending::Integer=get_last_sequence_id(),time::DateTime=Dates.now();encumbrances=false,enforced_through::Integer=ending)
    out = DataFrame(LedgerID=Int[],SequenceID=Int[],LocationID=Int[],IsSterile=Int[],RowID=Int[])
    t = db_time(time)
    pred = _visible_predicate("vl","?","?","?")
    for chunk in Iterators.partition(unique(locs),_id_chunk)
        append!(out,query_db("""
            SELECT o.LedgerID AS LedgerID, vl.SequenceID AS SequenceID, o.LocationID AS LocationID, o.IsSterile AS IsSterile, o.ID AS RowID
            FROM ObservedSterility o CROSS JOIN Ledger vl ON vl.ID = o.LedgerID AND $pred
            WHERE o.LocationID IN $(_marks(length(chunk)))""",(starting,ending,t,t,chunk...)))
    end
    out = out[sortperm(collect(zip(out.SequenceID,out.RowID))),:]
    if encumbrances # the planned ones come after every recorded entry, in the order they were encumbered
        planned = get_encumbered_sterility_observations(Vector{Int}(unique(locs)),time;enforced_through=enforced_through)
        out = vcat(out,planned)
    end
    return select(out,Not(:RowID))
end

# Replay one well's sterility observations at one sequence point (`rows` share a `LocationID` and `SequenceID`) on top
# of its most recent reconstructed state, as `_apply_content_observations!` does for components.
function _apply_sterility_observations!(all_locs,rows;touched=nothing)
    loc_id=rows[1,:LocationID]
    seq_id=rows[1,:SequenceID]
    after_same_slot = !isnothing(touched) && (Int(loc_id),Int(seq_id)) in touched
    entry=find_most_recent_entry(all_locs,loc_id,after_same_slot ? seq_id : seq_id-1)
    isnothing(entry) && return nothing
    loc=deepcopy(entry[2])
    loc isa CHESSCore.Well || return nothing
    for row in eachrow(rows)
        loc.sterile=row.IsSterile == 1
    end
    push_location!(all_locs,loc_id,seq_id,loc)
    isnothing(touched) || push!(touched,(Int(loc_id),Int(seq_id)))
    return nothing
end
