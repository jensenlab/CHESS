# Barcode events: the ledgered history of which location a barcode is attached to. `Barcodes` stays
# the table of what is attached now, and every write to it goes through `_record_barcode_event!` so the
# two change in the same transaction.

const _barcode_event_table_statements = (
    """
    CREATE TABLE IF NOT EXISTS BarcodeEvents(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        Barcode TEXT NOT NULL,
        LocationID INTEGER NOT NULL,
        Kind TEXT NOT NULL CHECK(Kind IN ('attach','detach')),
        Time INTEGER,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(Barcode) REFERENCES Barcodes(Barcode) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """,
    "CREATE INDEX IF NOT EXISTS idx_barcodeevents_barcode ON BarcodeEvents(Barcode);",
    "CREATE INDEX IF NOT EXISTS idx_barcodeevents_ledger ON BarcodeEvents(LedgerID);",
)

_create_barcode_event_table!(db) = foreach(s->DBInterface.execute(db,s),_barcode_event_table_statements)

# a database made before barcode events existed gains the table when it is connected to, and every
# barcode already attached to a location gets an attach event with no ledger entry and no time
function _ensure_barcode_events_table!()
    _table_exists("Barcodes") && !_table_exists("BarcodeEvents") || return nothing
    sql_transaction() do
        foreach(execute_db,_barcode_event_table_statements)
        execute_db("""INSERT INTO BarcodeEvents(LedgerID,Barcode,LocationID,Kind,Time)
            SELECT NULL,Barcode,LocationID,'attach',NULL FROM Barcodes WHERE LocationID IS NOT NULL ORDER BY rowid""")
    end
    return nothing
end

# the location `code` is attached to now, `missing` if it is recorded but unattached, `nothing` if it is not recorded
function _attached_location(code::AbstractString)
    df=query_db("SELECT LocationID FROM Barcodes WHERE Barcode = ?",(String(code),))
    nrow(df)==0 && return nothing
    return df[1,1]
end

# Append one event and bring `Barcodes` in line with it. The caller supplies the transaction.
function _record_barcode_event!(code::AbstractString,loc_id::Integer,kind::AbstractString,ledger_id::Integer,time::DateTime)
    execute_db("INSERT INTO BarcodeEvents(LedgerID,Barcode,LocationID,Kind,Time) Values(?,?,?,?,?)",
        (ledger_id,String(code),loc_id,kind,db_time(time)))
    execute_db("UPDATE Barcodes SET LocationID = ? WHERE Barcode = ?",(kind=="attach" ? loc_id : missing,String(code)))
    return nothing
end

# attach `code` (already recorded) to `loc_id`; a no-op when it is attached there already
function _attach_barcode!(code::AbstractString,loc_id::Integer,ledger_id::Integer,time::DateTime)
    current=_attached_location(code)
    isnothing(current) && error("barcode $code is not recorded; use upload_barcode first")
    if !ismissing(current)
        current==loc_id && return nothing
        error("barcode $code is already attached to location $current; detach it or use reassign_barcode!")
    end
    _record_barcode_event!(code,loc_id,"attach",ledger_id,time)
end

function _detach_barcode!(code::AbstractString,ledger_id::Integer,time::DateTime)
    current=_attached_location(code)
    isnothing(current) && error("barcode $code is not recorded")
    ismissing(current) && error("barcode $code is not attached to a location")
    _record_barcode_event!(code,current,"detach",ledger_id,time)
    return current
end

function _barcode_loc_id(location::Location)
    id=location_id(location)
    (isnothing(id) || ismissing(id)) && error("location must be committed before a barcode is attached to it")
    return id
end

"""
    detach_barcode!(bc::Barcode; ledger_id=nothing, time=Dates.now())

Detach `bc` from the location the database says it is attached to, and set its `location_id` to
`missing`. The detachment is a [`barcode_history`](@ref) event with its own ledger entry (or
`ledger_id`, if given), written in one transaction with the change to the `Barcodes` table. Throws an
error if the barcode is not recorded or is not attached. Returns the ID of the location it left.
"""
function detach_barcode!(bc::Barcode;ledger_id::Union{Integer,Nothing}=nothing,time::DateTime=Dates.now())
    old=sql_transaction() do
        _detach_barcode!(barcode(bc),isnothing(ledger_id) ? append_ledger() : ledger_id,time)
    end
    bc.location_id=missing
    return old
end

"""
    reassign_barcode!(bc::Barcode, location::Location; ledger_id=nothing, time=Dates.now())

Move `bc` from the location it is attached to, to `location`. It is one transaction with one ledger
entry: a detach event from the old location and an attach event to the new one. If the attach fails, the
detach is rolled back and `bc` is unchanged. If `bc` is not attached anywhere it is attached to
`location`. Throws an error if the barcode is not recorded.
"""
function reassign_barcode!(bc::Barcode,location::Location;ledger_id::Union{Integer,Nothing}=nothing,time::DateTime=Dates.now())
    new_id=_barcode_loc_id(location)
    sql_transaction() do
        l_id=isnothing(ledger_id) ? append_ledger() : ledger_id
        current=_attached_location(barcode(bc))
        isnothing(current) && error("barcode $(barcode(bc)) is not recorded; use upload_barcode first")
        current==new_id && return nothing
        ismissing(current) || _detach_barcode!(barcode(bc),l_id,time)
        _attach_barcode!(barcode(bc),new_id,l_id,time)
    end
    bc.location_id=new_id
    return nothing
end

"""
    barcode_history(code) -> DataFrame

Every attach and detach of the barcode `code` (a string or a [`Barcode`](@ref)), oldest first. The columns
are `ID`, `LedgerID`, `Kind` (`"attach"` or `"detach"`), `LocationID` and `Time`. A barcode that was
already attached when the events table was created has an attach event with `missing` ledger ID and time.
"""
function barcode_history(code::AbstractString)
    df=query_db("SELECT ID,LedgerID,Kind,LocationID,Time FROM BarcodeEvents WHERE Barcode = ? ORDER BY ID",(String(code),))
    df.Time=[ismissing(t) ? missing : julia_time(t) for t in df.Time]
    return df
end
barcode_history(bc::Barcode)=barcode_history(barcode(bc))
