const _current_db = Ref{Union{Nothing,SQLite.DB}}(nothing)

function _require_db()
    db = _current_db[]
    db === nothing && error("use connect_SQLite to connect to a database")
    return db
end

"""
    connect_SQLite(path; readonly=false)

Open the SQLite database at `path` and make it the database that every `CHESSDatabase` function
reads and writes. SQLite creates the file if it does not exist; use [`create_db`](@ref) to set up
the CHESS tables in a new file. Calling it again switches to a different database.

A database created before the `Chemicals` and `CompositionRules` tables became the `Species` and
`Dissolutions` tables is still readable only
after [`migrate_chemistry!`](@ref) is run on it; `connect_SQLite` warns when it finds one.

It also adds the tables and columns that later versions introduced, and the indexes reconstruction
relies on (see [`create_indexes!`](@ref)), if they are missing, at any size of database. The indexes are a
one-time cost, and a warning says when they were built.

With `readonly=true` the file is opened read-only, which must exist, and nothing is written to it: the tables,
columns and indexes above are not added, so reading a database made by an older version works but may be slower, and a write
(`upload`, `execute_db` with a statement that changes data, ...) throws. A single warning names the schema
pieces that are missing, if any. Use it to inspect a database that another process is writing to, or one on read-only storage.
"""
function connect_SQLite(path;readonly::Bool=false)
    db = readonly ? SQLite.DB(_readonly_uri(path)) : SQLite.DB(path)
    # wait for another writer instead of failing at once with "database is locked"
    SQLite.busy_timeout(db,10_000)
    # a connection opens with foreign keys off; it is a setting of the connection, so once is enough
    # (running it before every statement made each one re-check all statements still alive)
    DBInterface.execute(db, "PRAGMA foreign_keys = ON;")
    _current_db[] = db
    _warn_if_unmigrated()
    if readonly
        _warn_if_schema_missing()
        return nothing
    end
    _ensure_lot_tables!()
    _ensure_lot_expiry_column!()
    _ensure_containment_table!()
    _ensure_discard_table!()
    _ensure_name_table!()
    _ensure_void_table!()
    _ensure_encumbered_observation_table!()
    _ensure_encumbered_read_table!()
    _ensure_sterility_schema!()
    _ensure_selection_schema!()
    _ensure_read_strain_column!()
    _ensure_barcode_events_table!()
    _ensure_indexes!() # last, so the tables above are indexed too
    return nothing
end

# a SQLite URI that opens `path` read-only; `%`, `?` and `#` are the characters a URI path cannot hold
function _readonly_uri(path)
    isfile(path) || throw(ArgumentError("cannot open $path read-only: no such file"))
    escaped = replace(abspath(path),"%"=>"%25","?"=>"%3f","#"=>"%23")
    return "file:$escaped?mode=ro"
end

# the pieces of schema that the writing steps of `connect_SQLite` would have added
function _missing_schema_pieces()
    missing_pieces = String[]
    _table_exists("Locations") || return missing_pieces # not a CHESS database
    for t in ("ObservedLots","Containment","Discards","ObservedSterility")
        _table_exists(t) || push!(missing_pieces,t)
    end
    _table_exists("Encumbrances") && !_table_exists("EncumberedObservations") && push!(missing_pieces,"EncumberedObservations")
    _table_exists("Encumbrances") && !_table_exists("EncumberedReads") && push!(missing_pieces,"EncumberedReads")
    for column in ("Facet","Value")
        _table_exists("EncumberedObservations") && !_column_exists("EncumberedObservations",column) && push!(missing_pieces,"EncumberedObservations.$column")
    end
    _table_exists("ObservedLots") && !_column_exists("ObservedLots","Cost") && push!(missing_pieces,"ObservedLots.Cost")
    _table_exists("ObservedLots") && !_column_exists("ObservedLots","Expires") && push!(missing_pieces,"ObservedLots.Expires")
    for (table,column,_) in _sterility_columns
        _table_exists(table) && !_column_exists(table,column) && push!(missing_pieces,"$table.$column")
    end
    for (table,column,_) in _selection_columns
        _table_exists(table) && !_column_exists(table,column) && push!(missing_pieces,"$table.$column")
    end
    _table_exists("Encumbrances") && !_table_exists("EncumberedDiscards") && push!(missing_pieces,"EncumberedDiscards")
    isempty(_missing_indexes(_require_db())) || push!(missing_pieces,"indexes")
    return missing_pieces
end

function _warn_if_schema_missing()
    pieces = _missing_schema_pieces()
    isempty(pieces) || @warn "This database is opened read-only and is missing parts of the current schema ($(join(pieces,", "))), which are not added. Reads may be slower or fail; connect without readonly=true once to upgrade it."
    return nothing
end

# Parse a unit string read back from the database. Unitful.uparse (the function form, unlike the
# u"..." macro) only searches the unit modules it is given, so CHESS's own units (OD, RFU, X, xg
# from CHESSCore.JensenLabUnits) have to be listed explicitly.
_parse_unit(str::AbstractString) = Unitful.uparse(str;unit_context=[Unitful,CHESSCore.JensenLabUnits])

# The attribute of kind `kind` stored with `value` and `unit`. A stored attribute without a value has no unit to parse
# (caches written before the unit was fixed hold the text "missing" there).
_attribute_from_row(kind,value,unit) = ismissing(value) ? kind(missing) : kind(value*_parse_unit(unit))

"""
    execute_db(query::String)
    execute_db(query::String, params)

Run a SQL statement that changes the connected database (`INSERT`, `UPDATE`, `CREATE`, ...).
`params` fills the statement's `?` placeholders; prefer it over building SQL with string
interpolation. Foreign-key constraints are on for the connection (set by [`connect_SQLite`](@ref)). Throws an error if no
database is connected (see [`connect_SQLite`](@ref)).

See also: [`query_db`](@ref) for statements that return rows.
"""
function execute_db(query::String)
    db=_require_db()
    SQLite.execute(db, query)
end

# Read every row, then finalize the statement now instead of leaving it to the garbage collector.
function _query_frame(db,query,params)
    cursor = params === nothing ? DBInterface.execute(db, query) : DBInterface.execute(db, query, params)
    try
        return DataFrame(cursor)
    finally
        DBInterface.close!(cursor.stmt) # closing the cursor only resets it
    end
end

"""
    query_db(query::String) -> DataFrame
    query_db(query::String, params) -> DataFrame

Run a SQL query against the connected database and return the result as a `DataFrame`. `params`
fills the query's `?` placeholders. The statement is closed once its rows are read.

See also: [`execute_db`](@ref).
"""
query_db(query::String) = _query_frame(_require_db(), query, nothing)

function execute_db(query::String, params)
    db=_require_db()
    SQLite.execute(db, query, params)
end

query_db(query::String, params) = _query_frame(_require_db(), query, params)

"""
    sql_transaction(f::Function)

Run `f()` inside a SQL transaction on the connected database: if `f` throws, every write it made
is rolled back. Returns `f()`'s value. [`upload`](@ref) and [`update`](@ref) use this so an operation
and its database record succeed or fail together.
"""
function sql_transaction(f::Function)
    db=_require_db()
    try
        SQLite.transaction(f,db)
    catch
        delete!(_logged_libraries,db) # a library logged in the rolled back transaction is logged again by the next write
        rethrow()
    end
end

"""
    sql_commit(name::String)

Commit the named SQL savepoint on the connected database. Most code uses [`sql_transaction`](@ref)
instead.
"""
function sql_commit(name::String)
    db=_require_db()
    SQLite.commit(db,name)
end

"""
    sql_rollback(name::String)

Roll back to the named SQL savepoint on the connected database. Most code uses
[`sql_transaction`](@ref) instead.
"""
function sql_rollback(name::String)
    db=_require_db()
    SQLite.rollback(db,name)
end



function query_join_vector(entry::Vector{<:Number})
    return string("(",join(entry,","),")")
end

"""
    query_join_vector(entry::Vector{String})

Return `("(?,?,...)", Tuple(entry))` -- a parameterized `IN (...)` clause fragment (one `?` per
element) alongside the params to pass to [`execute_db`](@ref)/[`query_db`](@ref), instead of joining
raw strings directly into SQL text.
"""
function query_join_vector(entry::Vector{String})
    return string("(",join(fill("?",length(entry)),","),")"), Tuple(entry)
end


"""
    db_time(time::DateTime) -> Float64

Convert `time` to the Unix-time number the database stores. See [`julia_time`](@ref).
"""
function db_time(time::Dates.DateTime)
    return Dates.datetime2unix(time)
end 


"""
    julia_time(time::Real) -> DateTime

Convert a Unix-time number stored in the database back to a `DateTime`. Inverse of
[`db_time`](@ref).
"""
function julia_time(time::Real)
    return Dates.unix2datetime(time)
end 

"""
    get_all_attributes() -> DataFrame

Every attribute kind recorded in the connected database's `Attributes` table, with its base unit.
"""
function get_all_attributes()
    x="SELECT * FROM Attributes"
    return query_db(x)
end

"""
    sql_where(pairs::Pair{String}...)

Build a parameterized WHERE-clause fragment from `(column, value)` pairs, returning
`(sql_fragment, params)` -- pass `sql_fragment` in the query text and `params` as
[`execute_db`](@ref)/[`query_db`](@ref)'s second argument. `missing` compiles to `"col IS NULL"` with
no bound parameter (`= ?` never matches `NULL` under SQL's three-valued logic, whether the `NULL`
comes from a literal or a bound value); every other value compiles to `"col = ?"` with the value
collected into `params`.
"""
function sql_where(pairs::Pair{String}...)
    conds = String[]
    params = Any[]
    for (col,val) in pairs
        if ismissing(val)
            push!(conds, "$col IS NULL")
        else
            push!(conds, "$col = ?")
            push!(params, val)
        end
    end
    return join(conds," AND "), Tuple(params)
end

"""
    hash_bytes(x)

Return `hash(x)` (a `UInt64`) as its raw 8 bytes (`Vector{UInt8}`), for binding as a `BLOB` parameter
in hash-dedup columns (`CachedStocks`/`CachedChildSets`/`CachedAttributeSets`). Binding this directly
(rather than interpolating `hash(x)` as a bare numeric literal) stores and compares the exact 64-bit
value regardless of magnitude -- interpolating a `UInt64` above `typemax(Int64)` as a literal silently
loses precision (SQLite coerces it to `REAL`).
"""
hash_bytes(x) = reinterpret(UInt8,[hash(x)])