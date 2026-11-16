# Renames: the name of a location as a ledgered, revisable fact. `Locations.Name` keeps the name the
# location was created with; each `rename!` adds a row to `Names`, and the name in force at a sequence ID
# is the newest visible `Names` row at or before it (last write wins, like activity), falling back to
# `Locations.Name`. A name is a plain last-value lookup, not a replay, so no cache table is kept for it.

const _name_table_statements = (
    """
    CREATE TABLE IF NOT EXISTS Names(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        LocationID INTEGER,
        Name TEXT,
        Time INTEGER,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """,
    "CREATE INDEX IF NOT EXISTS idx_names_ledger ON Names(LedgerID);",
    "CREATE INDEX IF NOT EXISTS idx_names_name ON Names(Name);",
)

_create_name_table!(db) = foreach(s->DBInterface.execute(db,s),_name_table_statements)

# a database made before renames existed gains the table when it is connected to
function _ensure_name_table!()
    _table_exists("Locations") && !_table_exists("Names") && foreach(execute_db,_name_table_statements)
    return nothing
end

"""
    upload_rename(location::Location; ledger_id, time, instrument_id, instrument_time)

Commit the current [`name`](@ref) of `location` as a rename. Pure persistence: the in-memory change is
[`rename!`](@ref), normally run through `upload(rename!, location, new_name)` or
`update(rename!, location, new_name)`.
"""
function upload_rename(location::Location,new_name::AbstractString=name(location);ledger_id::Integer=append_ledger(),time::DateTime=Dates.now(),
        instrument_id::Union{Integer,Nothing}=nothing,instrument_time::Union{DateTime,Nothing}=nothing)
    execute_db("INSERT INTO Names(LedgerID,LocationID,Name,Time) Values(?,?,?,?)",
        (ledger_id,location_id(location),String(new_name),db_time(time)))
    return nothing
end

_name_sources(loc) = [("Names",["LocationID"=>loc],"")]

"""
    location_name(location_id::Integer, sequence_id=get_last_sequence_id(), time=Dates.now()) -> String

The name location `location_id` had as of `sequence_id` and `time`: the newest rename at or before that
point, or the name it was created with if it had not been renamed. Throws an error if the location is not
in the database.
"""
function location_name(location_id::Integer,sequence_id::Integer=get_last_sequence_id(),time::DateTime=Dates.now())
    created=query_db("SELECT Name FROM Locations WHERE ID = ?",(location_id,))
    nrow(created) == 0 && error("location id not found")
    ev=latest_visible_event(_name_sources(location_id),0,sequence_id,time)
    ev === nothing && return String(created[1,1])
    return String(_event_value(("Names",),"Name","LocationID")(1,location_id,ev.ledger_id))
end

# Set the names of `loc`, its ancestors and its direct children to the ones in force at (sequence_id, time).
# Wells are never renamed. Skipped at once when no location has ever been renamed.
function _apply_names!(loc::Location,sequence_id::Integer,time::DateTime)
    nrow(query_db("SELECT 1 FROM Names LIMIT 1")) == 0 && return nothing
    nodes=Location[]
    node=loc
    while node isa Location
        push!(nodes,node)
        node=CHESSCore.parent(node)
    end
    loc isa CHESSCore.GenericLocation && append!(nodes,[c for c in children(loc) if c isa Location])
    nodes=[n for n in nodes if !(n isa CHESSCore.Well) && !isnothing(location_id(n))]
    isempty(nodes) && return nothing
    renamed=Set{Int}()
    ids=unique(Int[location_id(n) for n in nodes])
    for chunk in Iterators.partition(ids,500)
        union!(renamed,query_db("SELECT DISTINCT LocationID FROM Names WHERE LocationID IN $(_in_marks(chunk))",Tuple(chunk)).LocationID)
    end
    for n in nodes
        location_id(n) in renamed && (n.name=location_name(location_id(n),sequence_id,time))
    end
    return nothing
end
