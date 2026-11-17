# Voiding an operation: withdrawing a ledgered operation that should never have been recorded.
#
# A void is a new revision of the operation's slot (see `replace_ledger`), recorded with
# `update(void!; replace=slot)`. The revision holds no operation rows, only a row in `Voids` that names the
# revision it supersedes. Every reconstruction finds an operation through the operation rows of the slot's
# current revision, so a voided slot contributes nothing to a replay, a trace, a cache or a history, and no
# reconstruction query needs to know about voids. The superseded revision stays in the ledger: a view taken as
# of a time before the void still contains the operation, so the ledger stays append-only and its past stays
# reproducible.
#
# Replacing a voided slot with an operation of the same kind as the one voided (`update(op!, ...; replace=slot)`)
# restores it. A void cannot be voided again.

const _void_table_statements = (
    """
    CREATE TABLE IF NOT EXISTS Voids(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER NOT NULL,
        VoidedLedgerID INTEGER NOT NULL,
        Time INTEGER,
        InstrumentID INTEGER,
        InstrumentTime INTEGER,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(VoidedLedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(InstrumentID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """,
    "CREATE UNIQUE INDEX IF NOT EXISTS idx_voids_ledger ON Voids(LedgerID);",
    "CREATE INDEX IF NOT EXISTS idx_voids_voided ON Voids(VoidedLedgerID);",
)

_create_void_table!(db) = foreach(s->DBInterface.execute(db,s),_void_table_statements)

# a database made before voids existed gains the table when it is connected to
function _ensure_void_table!()
    _table_exists("Locations") && !_table_exists("Voids") && foreach(execute_db,_void_table_statements)
    return nothing
end

"""
    void!(; instrument=nothing)

Marker operation for [`update`](@ref): `update(void!; replace=slot)` voids the operation at sequence ID `slot`.
It changes nothing in memory. See [`upload_void`](@ref) for what is recorded.
"""
void!(;instrument::Union{Location,Nothing}=nothing,kwargs...) = nothing

"""
    upload_void(; ledger_id, time, instrument_id, instrument_time)

Commit that the operation superseded by revision `ledger_id` of its slot is void. Pure persistence, like
[`upload_discard`](@ref): the revision is allocated by `update(void!; replace=slot)`. Throws an error if
`ledger_id` is not a revision of an existing slot, or the revision it supersedes is already void or holds no
operation.
"""
function upload_void(;ledger_id::Integer=append_ledger(),time::DateTime=now(),
        instrument_id::Union{Integer,Nothing}=nothing,instrument_time::Union{DateTime,Nothing}=nothing,kwargs...)
    prior = query_db("SELECT ID FROM Ledger WHERE SequenceID = ? AND ID < ? ORDER BY ID DESC LIMIT 1",(get_sequence_id(ledger_id),ledger_id))
    nrow(prior) == 0 && error("void! revises an existing entry; use update(void!; replace=slot)")
    voided = prior[1,1]
    isa_void(voided) && error("the entry at slot $(get_sequence_id(ledger_id)) is already void")
    nrow(tick_operations(voided)) == 0 && error("the entry at slot $(get_sequence_id(ledger_id)) holds no operation to void")
    execute_db("INSERT INTO Voids(LedgerID,VoidedLedgerID,Time,InstrumentID,InstrumentTime) Values(?,?,?,?,?)",
        (ledger_id,voided,db_time(time),instrument_id,_optional_db_time(instrument_time)))
    return nothing
end

"""
    isa_void(ledger_id::Integer) -> Bool

`true` if ledger entry `ledger_id` is a revision that voids the operation it supersedes.
"""
isa_void(ledger_id::Integer) = nrow(query_db("SELECT 1 FROM Voids WHERE LedgerID = ?",(ledger_id,))) > 0

"""
    voided_ledger_id(ledger_id::Integer) -> Union{Integer,Missing}

The ledger entry that revision `ledger_id` voids, or `missing` if `ledger_id` is not a void.
"""
function voided_ledger_id(ledger_id::Integer)
    out = query_db("SELECT VoidedLedgerID FROM Voids WHERE LedgerID = ?",(ledger_id,))
    return nrow(out) == 0 ? missing : out[1,1]
end

"""
    voided_slots(time::DateTime=Dates.now()) -> Vector{Int}

The sequence IDs whose current revision as of `time` is a void, in ascending order.
"""
function voided_slots(time::DateTime=Dates.now())
    out = query_db("""
        SELECT vl.SequenceID FROM Voids v INNER JOIN Ledger vl ON vl.ID = v.LedgerID
        WHERE vl.Time <= ? AND NOT EXISTS (SELECT 1 FROM Ledger r WHERE r.SequenceID = vl.SequenceID AND r.ID > vl.ID AND r.Time <= ?)
        ORDER BY vl.SequenceID""",(db_time(time),db_time(time)))
    return Vector{Int}(out.SequenceID)
end

# the entry that holds the operations a revision stands for: a void stands for the entry it voided
_operation_ledger_id(ledger_id::Integer) = coalesce(voided_ledger_id(ledger_id),ledger_id)
