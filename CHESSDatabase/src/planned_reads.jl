# Planned reads: a protocol plans that a location is read with a read kind (an absorbance, a photograph, ...), the way
# it plans a transfer. A read has no value in advance, so the row holds the location, the read kind and an optional unit.
#
# Completion is by order, not by a stored link: the k-th real read of that read kind on that location completes the k-th
# planned read of that kind on that location (planned reads in encumbrance order, real reads in ledger order). A real
# read is matched once. `Reads` holds no planned-time field, so the rule lives here and the matches are computed by
# query (`planned_read_matches`) or written to `EncumbranceCompletion` (`complete_planned_reads!`). Like any completion, a
# written one counts only while its real read is not void: voiding the read reopens the planned read, and the next real
# read completes it.

const _encumbered_read_table_statements = (
    """
    CREATE TABLE IF NOT EXISTS EncumberedReads(
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER,
        LocationID INTEGER,
        ReadType TEXT,
        Unit TEXT,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """,
)

_create_encumbered_read_table!(db) = foreach(s->DBInterface.execute(db,s),_encumbered_read_table_statements)

# a database made before planned reads existed gains the table when it is connected to
function _ensure_encumbered_read_table!()
    _table_exists("Encumbrances") && !_table_exists("EncumberedReads") && foreach(execute_db,_encumbered_read_table_statements)
    return nothing
end

"""
    plan_read!(loc::Location, kind::ReadKind, unit=nothing; kwargs...)

Marker operation for [`encumber`](@ref): `encumber(protocol_id, plan_read!, loc, kind)` plans a read of `kind` on `loc`.
It changes nothing in memory.
"""
plan_read!(loc::Location,kind::ReadKind,unit=nothing;kwargs...) = nothing

"""
    encumber_read(encumberid::Integer, loc::Location, kind::ReadKind, unit=nothing)

Record the planned read of `kind` on `loc` under encumbrance `encumberid`. [`encumber`](@ref) calls this for
`encumber(protocol_id, plan_read!, loc, kind)`. `unit` defaults to the read kind's own unit.
"""
function encumber_read(encumberid::Integer,loc::Location,kind::ReadKind,unit=nothing)
    u = isnothing(unit) ? kind.unit : unit
    execute_db("INSERT INTO EncumberedReads(EncumbranceID,LocationID,ReadType,Unit) Values(?,?,?,?)",
        (encumberid,location_id(loc),string(kind.name),isnothing(u) ? missing : string(u)))
    return nothing
end

get_encumbered_read(encumbrance_id::Integer) = query_db("SELECT * FROM EncumberedReads WHERE EncumbranceID = $encumbrance_id")

function isa_encumbered_read(encumbrance_id::Integer)
    return nrow(query_db("SELECT EncumbranceID FROM EncumberedReads WHERE EncumbranceID = $encumbrance_id")) == 1
end

"""
    planned_read_matches(encumbrance_ids::Vector{<:Integer}, sequence_id=get_last_sequence_id(), time=Dates.now()) -> Dict{Int,Int}

For the planned reads among `encumbrance_ids` that have no completion recorded (a completion whose real read is void is
not a completion), the ledger entry of the real read that
completes each, as of `sequence_id` and `time`. The k-th unmatched real read of the read kind on the location (in ledger
order) completes the k-th unmatched planned read. Real reads already used by a recorded completion are skipped, and a read
whose entry has been voided or replaced is not a read. Planned reads with no real read yet are absent from the result.
"""
function planned_read_matches(encumbrance_ids::Vector{<:Integer},sequence_id::Integer=get_last_sequence_id(),time::DateTime=Dates.now())
    matches = Dict{Int,Int}()
    (isempty(encumbrance_ids) || !_table_exists("EncumberedReads")) && return matches
    entry = query_join_vector(encumbrance_ids)
    planned = query_db("""SELECT r.EncumbranceID, r.LocationID, r.ReadType FROM EncumberedReads r
        WHERE r.EncumbranceID IN $entry AND NOT EXISTS (SELECT 1 FROM EncumbranceCompletion c WHERE c.EncumbranceID = r.EncumbranceID AND $(_completion_not_void(time)))
        ORDER BY r.EncumbranceID""")
    nrow(planned) == 0 && return matches
    ledger_time = db_time(time)
    groups = Dict{Tuple{Int,String},Vector{Int}}()
    for row in eachrow(planned)
        push!(get!(groups,(row.LocationID,row.ReadType),Int[]),row.EncumbranceID)
    end
    for ((loc,type),encs) in groups
        reals = query_db("""SELECT r.LedgerID FROM Reads r INNER JOIN Ledger l ON r.LedgerID = l.ID
            WHERE r.LocationID = ? AND r.Type = ? AND l.SequenceID <= ? AND l.Time <= ?
              AND NOT EXISTS (SELECT 1 FROM Ledger n WHERE n.SequenceID = l.SequenceID AND n.ID > l.ID AND n.Time <= ?)
              AND NOT EXISTS (SELECT 1 FROM EncumbranceCompletion c INNER JOIN EncumberedReads er ON er.EncumbranceID = c.EncumbranceID WHERE c.LedgerID = r.LedgerID)
            ORDER BY l.SequenceID, r.ID""",(loc,type,sequence_id,ledger_time,ledger_time))
        for (e,ledger_id) in zip(encs,reals.LedgerID)
            matches[e] = ledger_id
        end
    end
    return matches
end

"""
    complete_planned_reads!(protocol_id::Integer) -> Integer

Record the completion of every planned read of protocol `protocol_id` that a real read now completes (see
[`planned_read_matches`](@ref)). Returns the number of completions recorded.
"""
function complete_planned_reads!(protocol_id::Integer)
    matches = planned_read_matches(get_all_encumbrances(protocol_id))
    sql_transaction() do
        for (e,l) in sort!(collect(matches))
            upload_encumbrance_completion(e,l)
        end
    end
    return length(matches)
end

# the planned reads of each protocol that real reads complete but that no completion row records yet, by protocol
function _planned_read_progress(protocol_ids::Vector{<:Integer},sequence_id::Integer,time::DateTime)
    out = Dict{Int,Int}()
    for p in protocol_ids
        n = length(planned_read_matches(get_all_encumbrances(p),sequence_id,time))
        n > 0 && (out[p] = n)
    end
    return out
end
