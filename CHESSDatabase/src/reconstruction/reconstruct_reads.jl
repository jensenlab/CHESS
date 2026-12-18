
"""
    get_reads(location_id::Integer,sequence_id::Integer=get_last_sequence_id(),time::DateTime=Dates.now())

Return every `Reads` row for `location_id` up to `sequence_id`/`time`, as a `DataFrame`. Unlike
`get_*_caches` (e.g. `get_attribute_caches`), there is no latest-wins collapsing here -- reads
never supersede each other, only accumulate (see [`Read`](@ref)'s docstring).
"""
function _get_reads_global(location_id::Integer,sequence_id::Integer=get_last_sequence_id(),time::DateTime=Dates.now())
    ledger_time=db_time(time)
    return query_db("""
        SELECT r.* FROM Reads r INNER JOIN Ledger l ON r.LedgerID = l.ID
        WHERE l.SequenceID BETWEEN 0 AND ? AND l.Time <= ? AND r.LocationID = ?
        """,(sequence_id,ledger_time,location_id))
end

_reads_sort_key(row) = something(row.InstrumentTime,row.Time)

"""
    reconstruct_reads!(loc::Location,sequence_id::Integer=get_last_sequence_id(),time::DateTime=Dates.now(),max_cache::Integer=sequence_id;encumbrances=false)

Populate `loc`'s [`reads`](@ref) collection from the database, up to `sequence_id`/`time`, sorted by
`InstrumentTime` (falling back to the upload `Time` when `InstrumentTime` is unavailable) -- the sort
is what makes `reads(loc)` interpretable as a time series. `max_cache`/`encumbrances` are accepted (and
ignored) purely so [`reconstruct_location!`](@ref) can call every `reconstruct_*!` uniformly -- reads
have no cache/encumbrance layer (see [`get_reads`](@ref)).
"""
function reconstruct_reads!(loc::Location,sequence_id::Integer=get_last_sequence_id(),time::DateTime=Dates.now(),max_cache::Integer=sequence_id;encumbrances=false)
    rows=get_reads(CHESSCore.location_id(loc),sequence_id,time)
    for row in sort(collect(eachrow(rows));by=_reads_sort_key)
        record_read!(loc,_read_from_row(row))
    end
    return nothing
end

function _read_from_row(row)
    rk=read_kinds[Symbol(row.Type)]
    val = ismissing(row.Value) ? missing :
          ismissing(row.Unit)  ? row.Value :
          parse(Float64,row.Value)*_parse_unit(row.Unit)
    rd_time = ismissing(row.InstrumentTime) ? nothing : julia_time(row.InstrumentTime)
    strain = (hasproperty(row,:StrainComponentID) && !ismissing(row.StrainComponentID)) ? _strain_name(row.StrainComponentID) : nothing
    return rk(val,rd_time;strain)
end

_strain_name(component_id::Integer) = query_db("SELECT Name FROM Strains WHERE ComponentID = ?",(component_id,))[1,1]

# The newest `limit` reads of `loc`, recorded oldest first. Returns `true` when older reads were left out.
function _reconstruct_newest_reads!(loc::Location,limit::Integer,sequence_id::Integer,time::DateTime)
    rows=get_reads(CHESSCore.location_id(loc),sequence_id,time;limit=limit+1,newest_first=true)
    cut = nrow(rows) > limit
    rows = rows[1:min(limit,nrow(rows)),:]
    for row in reverse(collect(eachrow(rows)))
        record_read!(loc,_read_from_row(row))
    end
    return cut
end

"""
    reconstruct_reads(location_id::Integer,sequence_id::Integer=get_last_sequence_id(),time::DateTime=Dates.now(),max_cache::Integer=sequence_id;encumbrances=false)

Reconstruct a location by `location_id` and populate its [`reads`](@ref). See [`reconstruct_reads!`](@ref).
"""
function reconstruct_reads(location_id::Integer,sequence_id::Integer=get_last_sequence_id(),time::DateTime=Dates.now(),max_cache::Integer=sequence_id;encumbrances=false)
    n,t=get_location_info(location_id)
    loc=t(location_id,n)
    reconstruct_reads!(loc,sequence_id,time,max_cache;encumbrances=encumbrances)
    return loc
end

"""
    latest_read(location_id::Integer, kind, time::DateTime=Dates.now(); strain=nothing, sequence_id::Integer=get_last_sequence_id(), recorded_by::DateTime=Dates.now())

The latest read of `kind` (a [`ReadKind`](@ref) or its name) of the location at or before `time`, with its age, or
`nothing` if there is none. With `strain` (a [`Strain`](@ref) or its name), only reads that name that strain count.
The result is a `NamedTuple` `(read, age)`: the [`Read`](@ref) and `time` minus the time of the read (its
`InstrumentTime`, or the upload time when there is none). The value is not carried forward through later transfers, so
the age says how far to trust it. `time` bounds the time of the read; `sequence_id` and `recorded_by` bound what the ledger
knew (by default, everything recorded so far). A voided read, or one in a slot that was amended, is not a read.
"""
function latest_read(location_id::Integer,kind::Union{ReadKind,AbstractString,Symbol},time::DateTime=Dates.now();
        strain::Union{Nothing,Strain,AbstractString}=nothing,sequence_id::Integer=get_last_sequence_id(),recorded_by::DateTime=Dates.now())
    type = kind isa ReadKind ? string(kind.name) : string(kind)
    t = db_time(time)
    known = db_time(recorded_by)
    pred = _visible_predicate("vl","?","?","?")
    key = "COALESCE(r.InstrumentTime, r.Time)"
    params = Any[0,sequence_id,known,known,location_id,type]
    filter = ""
    if !isnothing(strain)
        found = query_db("SELECT ComponentID FROM Strains WHERE Name = ?",(strain isa Strain ? strain.name : String(strain),))
        nrow(found) == 0 && return nothing # no read can name a strain that is not recorded
        filter = " AND r.StrainComponentID = ?"
        push!(params,found[1,1])
    end
    push!(params,t)
    rows = query_db("""
        SELECT r.* FROM Reads r CROSS JOIN Ledger vl ON vl.ID = r.LedgerID AND $pred
        WHERE r.LocationID = ? AND r.Type = ?$filter AND $key <= ?
        ORDER BY $key DESC, r.ID DESC LIMIT 1""",Tuple(params))
    nrow(rows) == 0 && return nothing
    row = rows[1,:]
    read = _read_from_row(row)
    return (read = read,age = time - julia_time(something(row.InstrumentTime,row.Time)))
end
