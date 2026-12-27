




"""
    upload_operation(fun::Function) -> Function

The database-writing function that [`upload`](@ref) and [`update`](@ref) call to persist an operation
`fun`. Supported operations:

| Operation | Written by |
|---|---|
| `move_into!` | `upload_movement` |
| `transfer!` | [`upload_transfer`](@ref) |
| `discard!` | [`upload_discard`](@ref) |
| `remove_from_parent!` | [`upload_remove_from_parent`](@ref) |
| `set_attribute!` | `upload_environment_attribute` |
| `record_read!` | [`upload_read`](@ref) |
| `lock!`, `unlock!`, `toggle_lock!` | `upload_lock` |
| `activate!`, `deactivate!`, `toggle_activity!` | [`upload_activity`](@ref) |
| `rename!` | [`upload_rename`](@ref) |
| `assign_barcode!` | `update_barcode` |
| `observe!` | [`upload_observation`](@ref) |
| `void!` | [`upload_void`](@ref) |

Throws a `KeyError` for any other function.
"""
function upload_operation(fun::Function)
    opfun_dict=Dict(
        activate! => upload_activity,
        deactivate! => upload_activity,
        toggle_activity! => upload_activity,
        lock! => upload_lock,
        unlock! => upload_lock,
        toggle_lock! => upload_lock,
        move_into! => upload_movement,
        transfer! => upload_transfer,
        discard! => upload_discard,
        remove_from_parent! => upload_remove_from_parent,
        set_attribute! => upload_environment_attribute,
        record_read! => upload_read,
        rename! => upload_rename,
        assign_barcode! => update_barcode,
        observe! => upload_observation,
        void! => upload_void
    )
    return opfun_dict[fun]
end


# the keywords `upload`, `update` and `encumber` pass on to the operation and its writer
_operation_kwargs(aseptic::Nothing)=NamedTuple()
_operation_kwargs(aseptic::Bool)=(aseptic=aseptic,)

# the keywords that place a moved labware (`move_into!`, `observe!` of a parent): given to the operation only,
# since the writer reads the slot and placement the operation set on the child
_placement_kwargs(slot,placement)=merge(isnothing(slot) ? NamedTuple() : (slot=slot,),isnothing(placement) ? NamedTuple() : (placement=placement,))

"""
    upload(fun::Function,args...;ledger_id=nothing,time=Dates.now(),instrument=nothing,instrument_time=nothing,aseptic=nothing,class=nothing,slot=nothing,placement=nothing)

Execute and upload a CHESS operation to a CHESS Database. If an error occurs in either execution or uploading, [`upload`](@ref) rolls back any changes to the database and rethrows the error.

`aseptic` (`transfer!` and `discard!` only) is passed to the operation and recorded with it; left out, the operation's own default (`true`) applies.

`class` (`transfer!` and `discard!` only) is `Liquid`, `Solid`, `Strain` or `Solution`: the operation takes only that class of component (see [`withdraw!`](@ref)) and the class is recorded with it. Left out, every component is taken.

`slot` and `placement` (`move_into!` and the parent form of `observe!` only) are passed to the operation as in [`move_into!`](@ref). The slot and [`CHESSCore.Placement`](@ref) the child then holds (the anchor cell, rotation and stack end) are recorded with the movement.

See [`upload_operation`](@ref) for the list of supported operations. If `instrument` is given, it's
passed to `fun` itself (which gates capability, e.g. via `CHESSCore._check_capability`, for the operations that
support it: `move_into!`, `transfer!`, `discard!`, `remove_from_parent!`, `set_attribute!`, `record_read!` and `observe!`) and used to compute `instrument_id` for attribution when persisting --
`upload`/`update` don't re-check capability themselves, since it already happened inside `fun`.

# Examples

```julia
julia> connect_SQLite("test_db.db")

julia> upload(transfer!,locA,locB,5u"g")
julia> upload(set_attribute!,locA,Temperature(10u"°C"))
```
"""
function upload(fun::Function,args...;ledger_id::Union{Integer,Nothing}=nothing,time::DateTime=Dates.now(),
        instrument::Union{Location,Nothing}=nothing,instrument_time::Union{DateTime,Nothing}=nothing,aseptic::Union{Bool,Nothing}=nothing,class=nothing,
        slot=nothing,placement=nothing)
    op_kwargs=_operation_kwargs(aseptic,class)
    place_kwargs=_placement_kwargs(slot,placement)
    CHESSCore.assert_all_committed(args...)
    instrument_id = isnothing(instrument) ? nothing : location_id(instrument)
    up_fun=upload_operation(fun)
    _note_touched(args...,instrument)
    function upload_transaction()
        # the ledger slot is allocated inside the transaction (and first in it), so a failure rolls it back
        # and two writers cannot both take the same sequence ID
        l_id = isnothing(ledger_id) ? append_ledger() : ledger_id
        fun(args...;instrument=instrument,op_kwargs...,place_kwargs...)
        up_fun(args...;ledger_id=l_id,time=time,instrument_id=instrument_id,instrument_time=instrument_time,op_kwargs...)
        check_tick(l_id)
        return l_id
    end
    return sql_transaction(upload_transaction)
end


    




"""
    upload_activity(location::Location)

Add an entry to the `Activity` table for a [`Location`](@ref), recording whether it is active at the ledger entry.

Locations can be toggled between an active and inactive state. Activity can be used to show or hide locations in user interfaces.
"""
function upload_activity(location::Location;ledger_id::Integer=append_ledger(),time::DateTime=Dates.now(),
        instrument_id::Union{Integer,Nothing}=nothing,instrument_time::Union{DateTime,Nothing}=nothing)
    upload_time=db_time(time)
    execute_db("INSERT OR IGNORE INTO Activity(LedgerID,LocationID,IsActive,Time) Values(?,?,?,?)",
        (ledger_id,location_id(location),Int(is_active(location)),upload_time))
    return nothing
end

function upload_attribute(attribute::Attribute)
    execute_db("INSERT OR IGNORE INTO Attributes(Attribute,BaseUnit) Values(?,?)",
        (string(attribute_kind(attribute).name),string(attribute_unit(attribute))))
    return nothing
end
#=
function upload_barcode(bc::Barcode)
    loc_id=location_id(bc)
    if ismissing(loc_id)
        loc_id= "NULL"
    end 
    return execute_db("INSERT OR IGNORE INTO Barcodes(Barcode,LocationID,Name) Values($(string(barcode(bc))),$(loc_id),$(name(bc)))")
end 
=#


function upload_location_type(k)
    execute_db("INSERT OR IGNORE INTO LocationTypes(Name) Values(?)",(location_type_name(k),))
    return nothing
end


function upload_new_location(name::String,k;configuration=nothing)
    upload_location_type(k)
    execute_db("INSERT INTO Locations(Name,Type,TypeHash,Capacity,CapacityUnit,ConfigurationName,ConfigurationHash) Values(?,?,?,?,?,?,?)",
        (name,_location_row(k;configuration)...))
    id=query_db("SELECT Max(ID) FROM Locations")
    return id[1,1]
end

function upload_lock(location::Location;ledger_id::Integer=append_ledger(),time::DateTime=Dates.now(),
        instrument_id::Union{Integer,Nothing}=nothing,instrument_time::Union{DateTime,Nothing}=nothing)
    upload_time=db_time(time)
    execute_db("INSERT OR IGNORE INTO Locks(LedgerID,LocationID,IsLocked,Time) Values(?,?,?,?)",
        (ledger_id,location_id(location),Int(is_locked(location)),upload_time))
    return nothing
end

"""
    get_component_id(reagent::Reagent)

Return the `Components.ID`/`Reagents.ComponentID` of `reagent`, uploading it first if it is new.
Calls [`upload_component`](@ref), which shares a component between libraries that define the reagent alike and gives a differing definition a component of its own.
"""
get_component_id(reagent::Reagent) = upload_component(reagent)

"""
    upload_component(reagent::Reagent)

Return the component ID of `reagent`, which is identified by its name and type: a correction to its molecular
weight, density or [`dissolution`](@ref) keeps the ID. A new reagent gets a `Components` row, with its
origin library. When the definition differs from the latest snapshot, the `Reagents` and `Dissolutions` rows
take the new definition and a snapshot of it is stored (see [`record_definition!`](@ref)); the snapshot
includes the species the reagent dissolves into.

A reagent that no loaded library defines as it stands, such as a library reagent edited in the session, corrects
the component of its plain name. A library that defines the reagent differently from another library that stored it
gets a component of its own, named `library/name`.
"""
function upload_component(reagent::Reagent)
    log_libraries!()
    typ = string(nameof(typeof(reagent)))
    display = name(reagent)
    definition = _reagent_definition(reagent)
    hash = _definition_hash(_json(definition))
    libraries = _defining_libraries(ReagentEntry,display,(library,entry) ->
        CHESSCore.in_library(() -> _definition_hash(_json(_reagent_definition(CHESSCore.reagent_value(CHESSCore,entry)))) == hash,library))
    rows = query_db("""SELECT r.ComponentID AS id, r.Name AS name, c.Origin AS origin,
            (SELECT Hash FROM Definitions d WHERE d.Kind = 'Reagent' AND d.SubjectID = r.ComponentID ORDER BY d.RecordedAt DESC, d.ID DESC LIMIT 1) AS hash
        FROM Reagents r JOIN Components c ON c.ID = r.ComponentID
        WHERE r.Type = ? AND (r.Name = ? OR r.Name LIKE '%/%')""",(typ,display))
    rows = [(id = r.id,name = r.name,libraries = _origin_libraries(r.origin),hash = r.hash) for r in eachrow(rows)
        if r.name == display || endswith(r.name,"/"*display)]
    # a component defined in code, or in no loaded library, is identified by its name alone
    action,id = isempty(libraries) ? _legacy_choice(rows,display,hash) : _choose_component(rows,libraries,hash)
    if action === :same
        _join_origin!("Components","ID",id,libraries)
        return id
    elseif action === :update
        mw,d = definition["molecular_weight"],definition["density"]
        execute_db("UPDATE Reagents SET MolecularWeight = ?, Density = ?, CID = ? WHERE ComponentID = ?",(mw,d,pubchemid(reagent),id))
        execute_db("DELETE FROM Dissolutions WHERE ReagentComponentID = ?",(id,))
        isempty(libraries) || execute_db("UPDATE Components SET Origin = ? WHERE ID = ?",(join(libraries,","),id))
    else
        stored = _new_component_name(display,libraries,Set(r.name for r in rows))
        execute_db("INSERT INTO Components(Type,Origin) Values(?,?)",("Reagent",isempty(libraries) ? _origin(ReagentEntry,display) : join(libraries,",")))
        id=query_db("SELECT Max(ID) FROM Components")[1,1]
        execute_db("INSERT INTO Reagents(ComponentID,Name,Type,MolecularWeight,Density,CID) Values(?,?,?,?,?,?)",
            (id,stored,typ,definition["molecular_weight"],definition["density"],pubchemid(reagent)))
        _leave_origin!("Components","ID",rows,libraries)
    end
    upload_dissolution(id,reagent)
    record_definition!("Reagent",id,definition;origin=query_db("SELECT Origin FROM Components WHERE ID = ?",(id,))[1,1])
    return id
end

# A component with no defining library: found by its plain name, a changed definition is a correction.
function _legacy_choice(rows,display,hash)
    plain = [r for r in rows if r.name == display]
    isempty(plain) && return (:new,nothing)
    r = only(plain)
    isequal(r.hash,hash) ? (:same,r.id) : (:update,r.id)
end

# Add `libraries` to the origin of the row `id` of `table`, keeping the order of those already there.
function _join_origin!(table::AbstractString,key::AbstractString,id::Integer,libraries)
    isempty(libraries) && return nothing
    current = _origin_libraries(query_db("SELECT Origin FROM $table WHERE $key = ?",(id,))[1,1])
    joined = union(current,libraries)
    joined == current || execute_db("UPDATE $table SET Origin = ? WHERE $key = ?",(join(joined,","),id))
    nothing
end

# A component of its own for `libraries` takes them out of the origin of the rows that they diverged from, so that a
# row lists only the libraries whose definition it holds. A row left with no library keeps its origin.
function _leave_origin!(table::AbstractString,key::AbstractString,rows,libraries)
    for r in rows
        remaining = setdiff(r.libraries,libraries)
        (isempty(remaining) || remaining == r.libraries) && continue
        execute_db("UPDATE $table SET Origin = ? WHERE $key = ?",(join(remaining,","),r.id))
    end
    nothing
end

# the stored DNA of this name, as a component ID, or `nothing`
function _dna_id(name::AbstractString)
    found = query_db("SELECT ComponentID FROM Reagents WHERE Name = ? AND Type = 'DNA'",(name,))
    nrow(found) == 0 ? nothing : found[1,1]
end

"""
    get_component_id(d::DNA)

The component ID of the DNA named like `d`, uploading `d` if there is none. A recorded DNA is left as it is:
correct one with [`upload_component`](@ref).
"""
function get_component_id(d::DNA)
    id = _dna_id(name(d))
    isnothing(id) ? upload_component(d) : id
end

"""
    upload_component(d::DNA)

Record `d`, or correct the recorded DNA of the same name, and return its component ID. Every field `d` fills in
replaces the recorded one, and a field `d` leaves empty keeps the recorded value. A snapshot of the definition
is stored when it changes.
"""
function upload_component(d::DNA)
    log_libraries!()
    id = _dna_id(name(d))
    if isnothing(id)
        execute_db("INSERT INTO Components(Type,Origin) Values(?,?)",("Reagent",missing))
        id = query_db("SELECT Max(ID) FROM Components")[1,1]
        execute_db("INSERT INTO Reagents(ComponentID,Name,Type,MolecularWeight,Density,CID) Values(?,?,?,?,?,?)",
            (id,name(d),"DNA",_grams_per_mole(molecular_weight(d)),missing,missing))
    else
        d = _merge_dna(_reagent_from_definition(_definition_at("Reagent",id,Dates.now())),d)
        execute_db("UPDATE Reagents SET MolecularWeight = ? WHERE ComponentID = ?",(_grams_per_mole(molecular_weight(d)),id))
    end
    record_definition!("Reagent",id,_dna_definition(d))
    return id
end

"""
    get_dna(name::AbstractString; time=Dates.now()) -> DNA

The recorded DNA called `name`, with the definition current at `time`. Throws `ArgumentError` if there is none.
"""
function get_dna(name::AbstractString;time::DateTime=Dates.now())
    id = _dna_id(name)
    isnothing(id) && throw(ArgumentError("no DNA named \"$name\" is recorded"))
    get_component(id;time=time)
end

"""
    get_species_id(spc::Species)

Return the `Species.ID` of `spc`, which is identified by its name and charge, uploading it first if it is new
(see [`upload_species`](@ref)). A correction to its formula, molecular weight or PubChem ID keeps the ID: the
row takes the new definition and a snapshot of it is stored (see [`record_definition!`](@ref)).
"""
function get_species_id(spc::Species)
    log_libraries!()
    definition = _species_definition(spc)
    hash = _definition_hash(_json(definition))
    display = name(spc)
    libraries = _defining_libraries(SpeciesEntry,display,(library,entry) ->
        entry.charge == charge(spc) && _definition_hash(_json(_species_definition(CHESSCore.species_value(entry)))) == hash)
    rows = query_db("""SELECT s.ID AS id, s.Name AS name, s.Origin AS origin,
            (SELECT Hash FROM Definitions d WHERE d.Kind = 'Species' AND d.SubjectID = s.ID ORDER BY d.RecordedAt DESC, d.ID DESC LIMIT 1) AS hash
        FROM Species s WHERE s.Charge = ? AND (s.Name = ? OR s.Name LIKE '%/%')""",(charge(spc),display))
    rows = [(id = r.id,name = r.name,libraries = _origin_libraries(r.origin),hash = r.hash) for r in eachrow(rows)
        if r.name == display || endswith(r.name,"/"*display)]
    action,id = isempty(libraries) ? _legacy_choice(rows,display,hash) : _choose_component(rows,libraries,hash)
    if action === :same
        _join_origin!("Species","ID",id,libraries)
        return id
    elseif action === :update
        execute_db("UPDATE Species SET Formula = ?, MolecularWeight = ?, CID = ? WHERE ID = ?",
            (definition["formula"],definition["molecular_weight"],definition["pubchemid"],id))
        isempty(libraries) || execute_db("UPDATE Species SET Origin = ? WHERE ID = ?",(join(libraries,","),id))
    else
        stored = _new_component_name(display,libraries,Set(r.name for r in rows))
        execute_db("INSERT INTO Species(Name,Charge,Formula,MolecularWeight,CID,Origin) Values(?,?,?,?,?,?)",
            (stored,charge(spc),definition["formula"],definition["molecular_weight"],definition["pubchemid"],
             isempty(libraries) ? _origin(SpeciesEntry,display) : join(libraries,",")))
        id = query_db("SELECT Max(ID) FROM Species")[1,1]
        _leave_origin!("Species","ID",rows,libraries)
    end
    record_definition!("Species",id,definition;origin=query_db("SELECT Origin FROM Species WHERE ID = ?",(id,))[1,1])
    return id
end

# The natural key of a species row. A species with a formula stores the formula (as a canonical
# Hill-order string) and no molecular weight, since its weight derives from the formula. An opaque
# species stores the text "opaque" as its formula, and its average molecular weight if it has one. A
# species without a formula stores its molecular weight.
function _species_key(spc::Species)
    f = CHESSCore.formula(spc)
    if f isa CHESSCore.OpaqueFormula
        mw = molecular_weight(spc)
        mw = ismissing(mw) ? missing : ustrip(uconvert(u"g/mol",mw))
        return ["Name"=>name(spc),"Charge"=>charge(spc),"Formula"=>"opaque","MolecularWeight"=>mw]
    end
    ismissing(f) || return ["Name"=>name(spc),"Charge"=>charge(spc),"Formula"=>CHESSCore.formula_string(f),"MolecularWeight"=>missing]
    mw = molecular_weight(spc)
    mw = ismissing(mw) ? missing : ustrip(uconvert(u"g/mol",mw))
    return ["Name"=>name(spc),"Charge"=>charge(spc),"Formula"=>missing,"MolecularWeight"=>mw]
end

"""
    upload_species(spc::Species)

Store `spc` in the `Species` registry, or record its correction; the same as [`get_species_id`](@ref). A
`Species` never participates in a `Stock` directly, unlike the reagents of `Components`. Returns its
`Species.ID`.
"""
upload_species(spc::Species) = get_species_id(spc)

"""
    upload_dissolution(reagent_component_id::Integer, reagent::Reagent)

Persist `reagent`'s currently-resolved [`dissolution`](@ref) (`dissolution(reagent).products`) as
`Dissolutions` rows -- the DB counterpart of the in-memory `CHESSCore.dissolutions` registry. Called
whenever a `Reagent` component is uploaded, so a reagent reconstructed from the database (see
`get_component` in `reconstruction/reconstruct_contents.jl`) can restore its dissociation rule without depending on the
defining lab module being loaded in that session.
"""
function upload_dissolution(reagent_component_id::Integer,reagent::Reagent)
    for (spc,coeff) in dissolution(reagent).products
        spc_id=get_species_id(spc)
        execute_db("INSERT OR REPLACE INTO Dissolutions(ReagentComponentID,SpeciesID,Coefficient) Values(?,?,?)",
            (reagent_component_id,spc_id,coeff))
    end
    return nothing
end

"""
    get_component_id(str::Strain)

Return the `Components.ID`/`Strains.ComponentID` for `str`, uploading it first if it is new, and storing a snapshot of
its entry when the entry has changed since the last one (see [`upload_component`](@ref)).
"""
function get_component_id(str::Strain)
    exact = query_db("SELECT ComponentID FROM Strains WHERE Name = ?",(str.name,))
    if nrow(exact) == 0
        # a strain that was stored under its plain name before another library defined the name differently
        q = findfirst('/',str.name)
        if q !== nothing
            plain = query_db("SELECT s.ComponentID, c.Origin FROM Strains s JOIN Components c ON c.ID = s.ComponentID WHERE s.Name = ?",
                (str.name[q+1:end],))
            nrow(plain) == 1 && str.name[1:q-1] in _origin_libraries(plain[1,2]) && return plain[1,1]
        end
    end
    return upload_component(str)
end

function _strain_origin(name::AbstractString)
    try
        libraries = entry_origins(StrainEntry,name)
        isempty(libraries) ? missing : join(libraries,",")
    catch
        missing
    end
end

"""
    upload_component(str::Strain)

Return the component ID of `str`, which is identified by its internal name: a correction to its entry keeps the
ID. A new strain gets a `Components` and a `Strains` row. When the definition (the registered entry with its
taxon, constructs and marker species) differs from the latest snapshot, a snapshot of it is stored (see
[`record_definition!`](@ref) and [`get_strain_definition`](@ref)). A strain with no registered entry is its name
only.
"""
function upload_component(str::Strain)
    log_libraries!()
    found = query_db("SELECT ComponentID FROM Strains WHERE Name = ?",(str.name,))
    if nrow(found) == 1
        id = found[1,1]
    else
        execute_db("INSERT INTO Components(Type,Origin) Values(?,?)",("Strain",_strain_origin(str.name)))
        id=query_db("SELECT Max(ID) FROM Components")[1,1]
        execute_db("INSERT INTO Strains(ComponentID,Name) Values(?,?)",(id,str.name))
    end
    record_definition!("Strain",id,_strain_definition(str);origin=query_db("SELECT Origin FROM Components WHERE ID = ?",(id,))[1,1])
    return id
end




"""
    upload_transfer(source::Well,destination::Well,quant::Union{Unitful.Mass,Unitful.Volume,CHESSCore.Biomass},configuration::AbstractString="";ledger_id,time,instrument_id,instrument_time,aseptic,class)

Commit a transfer of `quant` from `source` to `destination`. `aseptic` and `class` are recorded with it (see [`transfer!`](@ref)).
"""
function upload_transfer(source::Well,destination::Well,quant::Union{Unitful.Mass,Unitful.Volume,CHESSCore.Biomass},configuration::AbstractString="";ledger_id::Integer=append_ledger(),time::DateTime=now(),
        instrument_id::Union{Integer,Nothing}=nothing,instrument_time::Union{DateTime,Nothing}=nothing,aseptic::Bool=true,class=nothing)
    upload_time=db_time(time)
    instrument_upload_time = isnothing(instrument_time) ? nothing : db_time(instrument_time)
    execute_db("""INSERT INTO Transfers(LedgerID,Source,Destination,Quantity,Unit,Time,InstrumentID,InstrumentTime,Aseptic,ComponentClass) Values(?,?,?,?,?,?,?,?,?,?)""",
        (ledger_id,location_id(source),location_id(destination),ustrip(quant),string(unit(quant)),upload_time,instrument_id,instrument_upload_time,Int(aseptic),_class_text(class)))
    return nothing
end



# the slot and placement are those `move_into!` set on `child`; `slot` and `placement` are accepted so that a tick can pass the
# keywords of the operation on to the writer
function upload_movement(parent::Location,child::Location,lock::Bool=false;ledger_id::Integer=append_ledger(),time::DateTime=now(),
        instrument_id::Union{Integer,Nothing}=nothing,instrument_time::Union{DateTime,Nothing}=nothing,slot=nothing,placement=nothing)
    upload_time=db_time(time)
    instrument_upload_time = isnothing(instrument_time) ? nothing : db_time(instrument_time)
    execute_db("INSERT OR IGNORE INTO Movements(LedgerID,Parent,Child,Slot,AnchorRow,AnchorCol,Rotation,StackEnd,Time,InstrumentID,InstrumentTime) Values(?,?,?,?,?,?,?,?,?,?,?)",
        (ledger_id,location_id(parent),location_id(child),_placement_values(child)...,upload_time,instrument_id,instrument_upload_time))
    if lock
        upload_lock(child;time=time) # only needed if the lock flag is true. This means that the lock state has changed (you had to be unlocked to move in the first place)
    end
    return nothing
end

function upload_environment_attribute(loc::Location,attr::Attribute;ledger_id::Integer=append_ledger(),time::Dates.DateTime=now(),
        instrument_id::Union{Integer,Nothing}=nothing,instrument_time::Union{DateTime,Nothing}=nothing)
    upload_time=db_time(time)
    instrument_upload_time = isnothing(instrument_time) ? nothing : db_time(instrument_time)
    val=CHESSCore.value(attr)
    if ismissing(val) || isunknown(val)
        val = missing
    end
    un = attribute_unit(attr)
    upload_attribute(attr)
    execute_db("""INSERT OR IGNORE INTO EnvironmentAttributes(LedgerID,LocationID,Attribute,Value,Unit,Time,InstrumentID,InstrumentTime) Values(?,?,?,?,?,?,?,?)""",
        (ledger_id,location_id(loc),string(attribute_kind(attr).name),val,string(un),upload_time,instrument_id,instrument_upload_time))
    return nothing
end


"""
    upload_barcode(bc::Barcode; ledger_id=nothing, time=Dates.now())

Record a barcode in the database, with its current location if it has one, in which case the attachment
is also recorded as an event (see [`barcode_history`](@ref)). A barcode already recorded is left unchanged.
"""
function upload_barcode(bc::Barcode;ledger_id::Union{Integer,Nothing}=nothing,time::DateTime=Dates.now())
    loc_id=location_id(bc)
    sql_transaction() do
        isnothing(_attached_location(barcode(bc))) || return nothing
        execute_db("INSERT INTO Barcodes(Barcode,LocationID,Name) Values(?,NULL,?)",(string(barcode(bc)),name(bc)))
        ismissing(loc_id) || _attach_barcode!(barcode(bc),loc_id,isnothing(ledger_id) ? append_ledger() : ledger_id,time)
    end
    return nothing
end

"""
    update_barcode(bc::Barcode, loc::Location; ledger_id, time, kwargs...)

Record in the database that `bc` is attached to `loc`: an attach event at `ledger_id`, and the current
location in the `Barcodes` table. An unrecorded barcode is recorded first. This is the database write for
`assign_barcode!` (see [`upload_operation`](@ref CHESSDatabase.upload_operation)). Throws an error if the database
has the barcode attached to a different location; attaching it to the location it already has writes nothing.
"""
function update_barcode(bc::Barcode,loc::Location;ledger_id::Union{Integer,Nothing}=nothing,time::DateTime=Dates.now(),kwargs...)
    loc_id=location_id(bc)
    if !ismissing(loc_id) && loc_id != location_id(loc)
        error("barcode location id does not match the supplied location")
    end
    new_id=_barcode_loc_id(loc)
    sql_transaction() do
        isnothing(_attached_location(barcode(bc))) &&
            execute_db("INSERT INTO Barcodes(Barcode,LocationID,Name) Values(?,NULL,?)",(string(barcode(bc)),name(bc)))
        _attach_barcode!(barcode(bc),new_id,isnothing(ledger_id) ? append_ledger() : ledger_id,time)
    end
    return nothing
end


"""
    upload_read(loc::Location,read::Read; ledger_id, time, instrument_id, instrument_time)

Persist `read` (a [`Read`](@ref)) for `loc`. Pure persistence -- matches
`upload_movement`/[`upload_transfer`](@ref)/`upload_environment_attribute`: the
in-memory mutation ([`record_read!`](@ref)) is the caller's responsibility (normally
`upload(record_read!,loc,read;instrument=...)`, which calls both). `instrument_time` is accepted and
ignored -- `read`'s own [`read_time`](@ref) is what's stored as `Reads.InstrumentTime`, since a `Read`
carries its own recorded time intrinsically. `Value`/`Unit` come from `quantity(read)`: quantitative
reads store a numeric string + unit; qualitative reads store the raw string with a `NULL` unit. A read that
names a strain ([`read_strain`](@ref)) stores its component ID in `Reads.StrainComponentID`, uploading the strain
if it is new; other reads store `NULL`.
"""
function upload_read(loc::Location,read::Read;ledger_id=append_ledger(),time::Dates.DateTime=now(),
        instrument_id::Union{Integer,Nothing}=nothing,instrument_time::Union{DateTime,Nothing}=nothing)
    upload_time=db_time(time)
    instrument_upload_time = isnothing(read_time(read)) ? nothing : db_time(read_time(read))
    q = quantity(read)
    val = (ismissing(q) || isunknown(q)) ? missing : is_qualitative(read_kind(read)) ? q : string(ustrip(q))
    un = (ismissing(q) || isunknown(q) || is_qualitative(read_kind(read))) ? missing : string(unit(q))
    strain_id = isnothing(read_strain(read)) ? missing : get_component_id(Strain(read_strain(read)))
    execute_db("INSERT OR IGNORE INTO Reads(LedgerID,LocationID,Type,Value,Unit,Time,InstrumentID,InstrumentTime,StrainComponentID) Values(?,?,?,?,?,?,?,?,?)",
        (ledger_id,location_id(loc),string(read_kind(read).name),val,un,upload_time,instrument_id,instrument_upload_time,strain_id))
    return nothing
end

# a database made before reads could name a strain gains the column when it is connected to
function _ensure_read_strain_column!()
    _table_exists("Reads") && !_column_exists("Reads","StrainComponentID") && execute_db("ALTER TABLE Reads ADD COLUMN StrainComponentID INTEGER")
    return nothing
end

"""
    upload_instrument_setting(instrument::Location,setting::String,value; ledger_id, time, instrument_time)

Append a new revision of `instrument`'s `setting` to `InstrumentSettings` -- the ledger's "amend"
operation for instrument settings, mirroring `upload_environment_attribute`'s shape.
`value` is stored as text (see the design note on `InstrumentSettings` -- settings may be non-numeric).
Returns `ledger_id` -- since `SequenceID` can shift after the fact (`insert_ledger`/`replace_ledger`),
resolve this revision's *current* sequence position later via `get_sequence_id(ledger_id)` rather than
caching a `SequenceID` directly.
"""
function upload_instrument_setting(instrument::Location,setting::String,value;ledger_id::Integer=append_ledger(),time::DateTime=now(),
        instrument_time::Union{DateTime,Nothing}=nothing)
    upload_time=db_time(time)
    instrument_upload_time = isnothing(instrument_time) ? nothing : db_time(instrument_time)
    execute_db("INSERT INTO InstrumentSettings(LedgerID,InstrumentID,Setting,Value,InstrumentTime,Time) Values(?,?,?,?,?,?)",
        (ledger_id,location_id(instrument),setting,string(value),instrument_upload_time,upload_time))
    return ledger_id
end



"""
    upload_experiment(name, user::String, is_public=false; time=Dates.now()) -> Integer

Create an experiment record and return its ID. Protocols and runs belong to an experiment.
"""
function upload_experiment(name::AbstractString,user::String,is_public=false;time=Dates.now())
    upload_time=db_time(time)
    execute_db("""INSERT INTO Experiments(Name,User,IsPublic,Time) Values(?,?,?,?)""",
        (name,user,Int(is_public),upload_time))
    return get_last_experiment_id()
end

"""
    upload_run(run::Run) -> Integer

Record `run` in the database and return its ID.
"""
function upload_run(run::Run)
    control_str = join(controls(run),",")
    blank_str = join(blanks(run),",")
    execute_db("INSERT OR IGNORE INTO Runs(ExperimentID,LocationID,Controls,Blanks) Values(?,?,?,?)",
        (experiment_id(run),location_id(run),control_str,blank_str))
    return get_last_run_id()
end





# The locations touched by each `upload_group` currently running, innermost last. `upload` and `update`
# add the locations among their arguments (and the instrument) to the innermost set.
const _group_touched = Vector{Set{Location}}()

_note_touched(args...) = isempty(_group_touched) || foreach(a->a isa Location && push!(_group_touched[end],a),args)

"""
    upload_group(f::Function) -> Any

Run `f()`, which calls [`upload`](@ref) and [`update`](@ref) several times, as one atomic unit: either
every operation in it is recorded or none is. Returns `f()`'s value.

All of `f`'s database work runs in one outer [`sql_transaction`](@ref); the transactions of the
individual operations nest inside it as savepoints. If anything in `f` throws, the ledger and every table
are rolled back to how they were before the group, every [`Location`](@ref) passed to an operation inside
the group (and every `instrument`) is reconstructed from the database so that no object keeps a change
the database does not have, and the error is rethrown. Locations that `f` changes without passing them to
`upload` or `update` are not reloaded.

Groups nest: an inner group that fails and is caught by `f` rolls back only its own operations, and an
inner group that succeeds commits or rolls back together with the outer one.

```julia
upload_group() do
    upload(transfer!,stock_well,plate[1,1],1u"mL")
    upload(transfer!,stock_well,plate[1,2],1u"mL") # if this throws, the first transfer is undone too
end
```
"""
function upload_group(f::Function)
    touched = Set{Location}()
    push!(_group_touched,touched)
    try
        result = sql_transaction(f)
        # a surviving inner group is only as final as the group around it
        length(_group_touched) > 1 && union!(_group_touched[end-1],touched)
        return result
    catch
        # undo the in-memory changes of the failed operations from the (rolled back) database
        for loc in touched
            try
                reconstruct_location!(loc)
            catch err
                @warn "could not reload a location after a failed upload_group" location=loc exception=err
            end
        end
        rethrow()
    finally
        pop!(_group_touched)
    end
end
