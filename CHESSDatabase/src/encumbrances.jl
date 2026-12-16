function encumber_operation(fun::Function)
    opfun_dict=Dict(
        activate! => encumber_activity,
        deactivate! => encumber_activity,
        toggle_activity! => encumber_activity,
        lock! => encumber_lock,
        unlock! => encumber_lock,
        toggle_lock! => encumber_lock,
        move_into! => encumber_movement,
        transfer! => encumber_transfer,
        discard! => encumber_discard,
        observe! => encumber_observation,
        set_attribute! => encumber_environment_attribute,
        plan_read! => encumber_read
    )
    return opfun_dict[fun]
end 





"""
    encumber(protocol_id::Integer, fun::Function, args...) -> Integer

Reserve a planned operation under protocol `protocol_id` without writing it to the ledger. `fun` is
applied to `args` in memory immediately, and the reservation is recorded in the matching
`Encumbered*` table. Returns the new encumbrance's ID. Nothing marks the encumbrance complete when
the real operation later happens; see [`upload_encumbrance_completion`](@ref). `aseptic` and `class` (for `transfer!` and `discard!`) are
recorded with the planned operation.
"""
function encumber(protocol_id::Integer,fun::Function,args...;aseptic::Union{Bool,Nothing}=nothing,class=nothing,slot=nothing,placement=nothing)
    encumber_op=encumber_operation(fun) 
    op_kwargs=_operation_kwargs(aseptic,class)
    place_kwargs=_placement_kwargs(slot,placement)
    function encumber_transaction()
    fun(args...;op_kwargs...,place_kwargs...)
    e_id=upload_encumbrance(protocol_id)
    encumber_op(e_id,args...;op_kwargs...)
    end 
    sql_transaction(encumber_transaction)
    return get_last_encumbrance_id(protocol_id)
end 

#=
macro protocol(experiment_id,name, expr)
    #=
    expt=Int(eval(experiment_id))
    expt_name=string(eval(name))
    if !isa(expt,Integer)
        error("provide an integer experiment id")
    end 

    if !isa(expt_name,String)
        error("provide a string protocol name")
    end 
    =#
    hd=expr.head
    args=expr.args
    if hd == :block 
        return esc(quote 
            expt=$experiment_id
            expt_name=$name
            p_id=upload_protocol(expt,expt_name)
            println("trigger_up")
            for arg in $args
                if arg isa Expr
                    println(typeof(arg))
                    println(typeof(p_id))
                    println(arg)
                    @encumber p_id arg
                end
            end 
        end)
    else
        return esc(quote
            expt=$experiment_id
            expt_name=$name
            p_id=upload_protocol(expt,expt_name)
            println("trigger_low")
            @encumber p_id $expr
        end)
    end 
end 
=#

"""
    get_last_encumbrance_id(protocol_id::Integer) -> Integer

The ID of the most recently created encumbrance in protocol `protocol_id`.
"""
function get_last_encumbrance_id(protocol_id::Integer)

    e_id=query_db("""
    SELECT Max(ID) FROM Encumbrances WHERE ProtocolID = $protocol_id""")[1,1]
    return e_id 
end 

"""
    get_last_protocol_id(experiment_id::Integer) -> Integer

The ID of the most recently created protocol in experiment `experiment_id`.
"""
function get_last_protocol_id(experiment_id::Integer)
    p_id = query_db("""
    SELECT Max(ID) FROM Protocols WHERE ExperimentID = $experiment_id""")[1,1]
    return p_id 
end 






"""
    upload_protocol(exp_id::Integer, name, ledger_id_entered_at=get_last_ledger_id(), estimate=Dates.Time(0); enforce=true) -> Integer

Create a protocol named `name` in experiment `exp_id`: a group of encumbrances. `estimate` is the
protocol's expected duration. With `enforce=true`, the protocol's encumbrances are included in
reconstructions that ask for encumbrances. Returns the new protocol's ID. `(exp_id, name)` must be
unique.
"""
function upload_protocol(exp_id::Integer,name::AbstractString,ledger_id_entered_at::Integer=get_last_ledger_id(), estimate::Dates.Time=Dates.Time(0);enforce=true)
    est_time=Dates.millisecond(estimate)
    execute_db("""
    INSERT INTO Protocols(ExperimentID,Name,LedgerIDCreatedAt,EstimatedTime) Values(?,?,?,?);
    """,(exp_id,string(name),ledger_id_entered_at,est_time))
    p_id=get_last_protocol_id(exp_id)
    if enforce
        upload_protocol_enforcement(p_id,true)
    end
    return p_id
end

function upload_protocol_enforcement(protocol_id::Integer,is_enforced::Bool;time=Dates.now())
    upload_time=db_time(time)
    ledger_id=append_ledger()
    execute_db("""INSERT INTO ProtocolEnforcement(ProtocolID,LedgerID,IsEnforced,Time) Values(?,?,?,?)""",
        (protocol_id,ledger_id,Int64(is_enforced),upload_time))
    return nothing
end

"""
    upload_encumbrance(protocol_id::Integer) -> Integer

Create an empty encumbrance in protocol `protocol_id` and return its ID. [`encumber`](@ref) calls
this and then records the planned operation against it.
"""
function upload_encumbrance(protocol_id::Integer, is_enforced::Bool=true;time=Dates.now())

    execute_db("""
    INSERT INTO Encumbrances(ProtocolID) Values (?)""",(protocol_id,))
    e_id=get_last_encumbrance_id(protocol_id)
    return e_id
end


"""
    upload_encumbrance_completion(encumbrance_id::Integer, ledger_id::Integer)

Mark encumbrance `encumbrance_id` as completed by the operation recorded at `ledger_id`. This is
always an explicit call: performing the real operation does not complete an encumbrance by itself. A
completion counts only while the operation at `ledger_id` is not void (see [`void!`](@ref)): voiding the
operation makes the encumbrance read as incomplete, and restoring it makes the encumbrance complete again.
"""
function upload_encumbrance_completion(encumbrance_id::Integer,ledger_id::Integer) # pair an encumbrance to a ledger operation
    execute_db("""
    INSERT INTO EncumbranceCompletion(EncumbranceID,LedgerID) Values(?,?)""",(encumbrance_id,ledger_id))
    return nothing
end


function encumber_transfer(encumberid::Integer, source::Well,destination::Well,quant::Union{Unitful.Mass,Unitful.Volume,CHESSCore.Biomass},configuration::AbstractString="";aseptic::Bool=true,class=nothing)
    execute_db("""
    INSERT INTO EncumberedTransfers(EncumbranceID,Source,Destination,Quantity,Unit,Configuration,Aseptic,ComponentClass) Values(?,?,?,?,?,?,?,?)""",
        (encumberid,location_id(source),location_id(destination),ustrip(quant),string(unit(quant)),configuration,Int(aseptic),_class_text(class)))
    return nothing
end

function encumber_discard(encumberid::Integer, source::Well,quant::Union{Unitful.Mass,Unitful.Volume,CHESSCore.Biomass};aseptic::Bool=true,class=nothing)
    execute_db("""
    INSERT INTO EncumberedDiscards(EncumbranceID,Source,Quantity,Unit,Aseptic,ComponentClass) Values(?,?,?,?,?,?)""",
        (encumberid,location_id(source),ustrip(quant),string(unit(quant)),Int(aseptic),_class_text(class)))
    return nothing
end



function encumber_environment_attribute(encumberid::Integer,loc::Location,attr::Attribute)
    upload_attribute(attr)
    val=quantity(attr)
    execute_db("""INSERT INTO EncumberedEnvironments(EncumbranceID,LocationID,Attribute,Value,Unit) Values(?,?,?,?,?)""",
        (encumberid,location_id(loc),string(attribute_kind(attr).name),ustrip(val),string(unit(val))))
    return nothing
end



function encumber_movement(encumberid::Integer,parent::Location,child::Location,lock::Bool=false)
    execute_db("""INSERT INTO EncumberedMovements(EncumbranceID,Parent,Child,Slot,AnchorRow,AnchorCol,Rotation,StackEnd) Values(?,?,?,?,?,?,?,?)""",
        (encumberid,location_id(parent),location_id(child),_placement_values(child)...))
    if lock
        encumber_lock(encumberid,child) # only needed if the lock flag is true. This means that the lock state has changed (you had to be unlocked to move in the first place)
    end
    return nothing
end


function encumber_lock(encumberid::Integer,loc::Location)
    execute_db("INSERT INTO EncumberedLocks(EncumbranceID,LocationID,Lock) Values(?,?,?)",
        (encumberid,location_id(loc),Int(is_locked(loc))))
    return nothing
end

function encumber_activity(encumberid::Integer,loc::Location)
    execute_db("INSERT INTO EncumberedActivity(EncumbranceID,LocationID,Activate) Values(?,?,?)",
        (encumberid,location_id(loc),Int(is_active(loc))))
    return nothing
end


"""
    encumber_cache(encumberid::Integer, loc::Location)

Store a snapshot of `loc`'s state under encumbrance `encumberid`, the encumbrance counterpart of
[`cache`](@ref), for reconstructions that include planned operations.
"""
function encumber_cache(encumberid::Integer, loc::Location)
    encumber_cache_parent(encumberid,loc)

    encumber_cache_children(encumberid,loc)
    
    encumber_cache_environment(encumberid,loc)
    encumber_cache_lock_activity(encumberid,loc)
    if typeof(loc) <: CHESSCore.Well
        encumber_cache_contents(encumberid,loc)
    end 
    return nothing
end 


function encumber_cache_contents(encumberid::Integer,loc::Well)
    stock_id=cache(stock(loc))
    execute_db("INSERT INTO EncumberedCachedContents(EncumbranceID,LocationID,StockID,IsSterile) Values(?,?,?,?)",
        (encumberid,location_id(loc),stock_id,Int(loc.sterile)))
    return nothing
end

function encumber_cache_parent(encumberid::Integer,loc::Location)
    parent_id=location_id(parent(loc))
    execute_db("INSERT INTO EncumberedCachedAncestors(EncumbranceID,LocationID,ParentID) Values(?,?,?)",
        (encumberid,location_id(loc),parent_id))
    return nothing
end


function encumber_cache_children(encumberid::Integer,loc::Location)
    child_set_id=cache_children_helper(_cached_children(loc))

    execute_db("INSERT INTO EncumberedCachedDescendants(EncumbranceID,LocationID,ChildSetID) Values(?,?,?)",
        (encumberid,location_id(loc),child_set_id))
    return nothing
end

function encumber_cache_environment(encumberid::Integer,loc::Location)

    attr_set_id=cache(attributes(loc))
    execute_db("INSERT INTO EncumberedCachedEnvironments(EncumbranceID,LocationID,AttributeSetID) Values(?,?,?)",
        (encumberid,location_id(loc),attr_set_id))
    return nothing
end

function encumber_cache_lock_activity(encumberid::Integer,loc::Location)
    execute_db("INSERT INTO EncumberedCachedLockActivity(EncumbranceID,LocationID,IsLocked,IsActive) Values(?,?,?,?)",
        (encumberid,location_id(loc),is_locked(loc),is_active(loc)))
    return nothing
end



function get_all_encumbrances(protocol_id::Integer) 
    out=query_db("""SELECT ID FROM Encumbrances WHERE ProtocolID = $protocol_id ORDER BY ID""")
    return out[:,"ID"]
end 


# SQL condition on a completion row `c`: its operation's slot is not void at `time`. A completion names one
# revision of a slot, so every revision of a voided slot is excluded; replacing the void restores it.
function _completion_not_void(time::DateTime)
    slots = voided_slots(time)
    return "c.LedgerID NOT IN (SELECT ID FROM Ledger WHERE SequenceID IN ($(isempty(slots) ? "-1" : join(slots,","))))"
end

# SQL condition on an encumbrance ID `id`: no operation has completed it as of the sequence point `through` at
# `time`, so reconstructions with planned operations still apply it. Once the real operation is on the ledger it
# stands for the planned one. A completion counts from the slot of its operation, and not while that slot is void.
function _encumbrance_pending(id::AbstractString,through::Integer,time::DateTime)
    return """NOT EXISTS (SELECT 1 FROM EncumbranceCompletion c INNER JOIN Ledger cl ON cl.ID = c.LedgerID
        WHERE c.EncumbranceID = $id AND cl.SequenceID <= $through AND cl.Time <= $(db_time(time)) AND $(_completion_not_void(time)))"""
end

function get_encumbrance_completion(encumbrance_ids::Vector{<:Integer},sequence_id::Integer=get_last_sequence_id(),time::DateTime=Dates.now())
    ledger_time=db_time(time)
    entry =query_join_vector(encumbrance_ids) 
    out=query_db("""
        WITH y (EncumbranceID, LedgerID) 
        AS(
        SELECT Max(EncumbranceID),LedgerID FROM EncumbranceCompletion c  WHERE EncumbranceID in $entry AND $(_completion_not_void(time)) Group BY EncumbranceID) 

        SELECT * FROM y 
        """
    )
    out_ledger= Union{Integer,Missing}[]
    complete=Bool[]
    for e in encumbrance_ids 
        idx= findfirst(x->x==e,out[:,"EncumbranceID"])
        if isnothing(idx)
            push!(out_ledger,missing)
            push!(complete,false)
        else
            push!(out_ledger,out[:,"LedgerID"][idx])
            push!(complete,true)
        end 
    end 
    pending = planned_read_matches(Vector{Int}(encumbrance_ids[.!complete]),sequence_id,time) # planned reads that a real read completes by order
    for (i,e) in enumerate(encumbrance_ids)
        haskey(pending,e) && (out_ledger[i]=pending[e]; complete[i]=true)
    end
    return DataFrame(EncumbranceID=encumbrance_ids,LedgerID=out_ledger,IsComplete=complete)
end 


function get_all_protocols(sequence_id::Integer=get_last_sequence_id(),time::DateTime=Dates.now();enforced_only=true)
    starting=0 
    ending = sequence_id
    ledger_time=db_time(time)
    out= query_db("""
    With protocol_info(ExperimentID,ProtocolID,Name,UploadLedgerID,LedgerID,IsEnforced) AS( 
    SELECT p.ExperimentID , p.ID, p.Name ,p.LedgerIDCreatedAt, e.LedgerID, e.IsEnforced FROM Protocols p INNER JOIN ProtocolEnforcement e ON p.ID = e.ProtocolID
    ),
    ledger_subset (ID,SequenceID,Time)
        AS(
            SELECT ID, SequenceID,Time FROM Ledger WHERE Time <= $ledger_time AND SequenceID BETWEEN $starting AND $ending
            ),
    y (ExperimentID, ProtocolID, Name, UploadLedgerID,LedgerID, IsEnforced) AS( 
    
    SELECT p.ExperimentID, p.ProtocolID, p.Name, p.UploadLedgerID,Max(p.LedgerID),p.IsEnforced FROM protocol_info p INNER JOIN ledger_subset l ON p.LedgerID = l.ID GROUP BY p.ProtocolID
    ),
    z (ExperimentID, ExperimentName,ProtocolID, Name, UploadLedgerID,IsEnforced) AS(
    SELECT y.ExperimentID,Experiments.Name,y.ProtocolID,y.Name,y.UploadLedgerID,y.IsEnforced FROM y INNER JOIN Experiments ON y.ExperimentID =Experiments.ID 
    )

    SELECT * FROM z
    """
    )

    if enforced_only
        out = subset(out , :IsEnforced => x -> x .== 1)
    end 
    return out 
end 




function get_protocol_status(protocol_ids::Vector{<:Integer},sequence_id::Integer=get_last_sequence_id(),time::DateTime=Dates.now())
    ledger_id =get_last_ledger_id(sequence_id,time)
    entry =query_join_vector(protocol_ids)
    out=query_db("""
    
    With Complete(ProtocolID,Complete,Total) AS( 
    SELECT e.ProtocolID, Count(c.LedgerID<=$ledger_id),Count(e.ID) FROM Encumbrances e LEFT JOIN EncumbranceCompletion c ON c.EncumbranceID = e.ID AND $(_completion_not_void(time)) GROUP BY e.ProtocolID
    )
    SELECT * FROM Complete WHERE ProtocolID in $entry
    """
    )
    pending=_planned_read_progress(Vector{Int}(out.ProtocolID),sequence_id,time) # completed planned reads not yet recorded
    out.Complete = [c + get(pending,p,0) for (c,p) in zip(out.Complete,out.ProtocolID)]
    return out 
end 



function get_encumbered_transfer(encumbrance_id::Integer) 
    x="SELECT * FROM EncumberedTransfers WHERE EncumbranceID = $encumbrance_id"
    return query_db(x)
end 

function get_encumbered_discard(encumbrance_id::Integer)
    x="SELECT * FROM EncumberedDiscards WHERE EncumbranceID = $encumbrance_id"
    return query_db(x)
end

function get_encumbered_movement(encumbrance_id::Integer)
    x="SELECT * FROM EncumberedMovements WHERE EncumbranceID = $encumbrance_id"
    return query_db(x)
end 

function get_encumbered_environment_attribute(encumbrance_id::Integer)
    x="SELECT * FROM EncumberedEnvironments WHERE EncumbranceID = $encumbrance_id"
    return query_db(x)
end 
function get_encumbered_lock(encumbrance_id::Integer)
    x="SELECT * FROM EncumberedLocks WHERE EncumbranceID = $encumbrance_id"
    return query_db(x)
end 
function get_encumbered_activity(encumbrance_id::Integer)
    x="SELECT * FROM EncumberedActivity WHERE EncumbranceID = $encumbrance_id"
    return query_db(x)
end 



function get_encumbrance_operation(encumbrance_id::Integer)
    if isa_encumbered_transfer(encumbrance_id)
        return get_encumbered_transfer
    elseif isa_encumbered_discard(encumbrance_id)
        return get_encumbered_discard
    elseif isa_encumbered_movement(encumbrance_id)
        return get_encumbered_movement
    elseif isa_encumbered_environment_attribute(encumbrance_id)
        return get_encumbered_environment_attribute
    elseif isa_encumbered_lock(encumbrance_id)
        return get_encumbered_lock
    elseif isa_encumbered_activity(encumbrance_id)
        return get_encumbered_activity
    elseif isa_encumbered_observation(encumbrance_id)
        return get_encumbered_observation
    elseif isa_encumbered_read(encumbrance_id)
        return get_encumbered_read
    else
        error("encumbrance operation not supported")
    end 

end 






function isa_encumbered_transfer(encumbrance_id::Integer)

    x=" SELECT  EncumbranceID FROM EncumberedTransfers WHERE EncumbranceID = $encumbrance_id"
    out=query_db(x)
    if nrow(out) == 1 
        return true 
    else 
        return false
    end
end 


function isa_encumbered_discard(encumbrance_id::Integer)
    return nrow(query_db("SELECT 1 FROM EncumberedDiscards WHERE EncumbranceID = ?",(encumbrance_id,))) > 0
end


function isa_encumbered_movement(encumbrance_id::Integer)
    x=" SELECT EncumbranceID FROM EncumberedMovements WHERE EncumbranceID = $encumbrance_id"
    out=query_db(x)
    if nrow(out) == 1 
        return true 
    else 
        return false
    end
end 

function isa_encumbered_environment_attribute(encumbrance_id::Integer)
    x= "SELECT EncumbranceID FROM EncumberedEnvironments WHERE EncumbranceID = $encumbrance_id"
    out=query_db(x)
    if nrow(out) == 1 
        return true 
    else 
        return false
    end
end 


function isa_encumbered_lock(encumbrance_id::Integer)
    x= "SELECT EncumbranceID FROM EncumberedLocks WHERE EncumbranceID = $encumbrance_id"
    out=query_db(x)
    if nrow(out) == 1 
        return true 
    else 
        return false
    end
end 

function isa_encumbered_activity(encumbrance_id::Integer)
    x= "SELECT EncumbranceID FROM EncumberedActivity WHERE EncumbranceID = $encumbrance_id"
    out=query_db(x)
    if nrow(out) == 1 
        return true 
    else 
        return false
    end
end 


const encumbrance_operation_names=Dict(
    get_encumbered_transfer => "Transfer",
    get_encumbered_discard => "Discard",
    get_encumbered_movement => "Movement",
    get_encumbered_environment_attribute => "Environment Attribute",
    get_encumbered_lock => "Lock",
    get_encumbered_activity => "Activity",
    get_encumbered_observation => "Observation",
    get_encumbered_read => "Read",
)






"""
    get_encumbrance_status(protocol_id, sequence_id=get_last_sequence_id(), time=Dates.now()) -> DataFrame

One row per encumbrance of protocol `protocol_id`: its `EncumbranceID`, the name of its `Operation` (such as
`"Movement"`, `"Read"`, `Lock` or `Activity`), the `LedgerID` of the operation that completed it and `IsComplete`,
as of the given ledger position. An encumbrance counts as complete while the operation that completes it is not void.
"""
function get_encumbrance_status(protocol_id::Integer,sequence_id=get_last_sequence_id(),time::DateTime=Dates.now())
    encumbrances=get_all_encumbrances(protocol_id) 
    operations = get_encumbrance_operation.(encumbrances)

    names = map( x-> encumbrance_operation_names[x] , operations)
    enc_df=DataFrame(EncumbranceID=encumbrances, Operation=names) 
    completion=get_encumbrance_completion(encumbrances,sequence_id,time)
    df = DataFrames.leftjoin(enc_df,completion, on = :EncumbranceID)

    return df 
end 


