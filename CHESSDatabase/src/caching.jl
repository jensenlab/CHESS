"""
    cache(loc::Location, sequence_id=nothing, time=Dates.now())

Store a snapshot of `loc`'s current parent, children, environment, lock and activity state, and
(for a well) contents, stamped with the ledger entry at `sequence_id` (default: the end of the
ledger). Later reconstructions start from the snapshot instead of replaying the whole history.
`loc` and everything inside it must already be committed. Caching is always explicit; nothing
caches automatically. See the Caching & Repair manual chapter.
"""
function cache(loc::Location,sequence_id::Union{Integer,Nothing}=nothing,time::DateTime=Dates.now())
    CHESSCore.assert_all_committed(loc)
    CHESSCore.assert_all_committed(get_all_within(loc,Location)...)
    sequence_id = something(sequence_id, get_last_sequence_id())
    ledger_id=get_last_ledger_id(sequence_id)
    cache_parent(loc,ledger_id,time)
    cache_children(loc,ledger_id,time)
    cache_environment(loc,ledger_id,time)
    cache_lock_activity(loc,ledger_id,time)
    if typeof(loc) <: CHESSCore.Well
        cache_contents(loc,ledger_id,time)
    end
    return nothing
end


function cache_parent(loc::Location,ledger_id::Integer,time::DateTime=Dates.now())
    upload_time=db_time(time)
    parent_id=location_id(parent(loc))
    execute_db("INSERT INTO CachedAncestors(LocationID,ParentID,LedgerID,Time) Values(?,?,?,?)",
        (location_id(loc),parent_id,ledger_id,upload_time))
    return nothing
end

# The children a cache records: the wells of a labware, as the matrix that gives each its row and column, with the
# occupants of its open slots and where they sit (see `cache_children_helper(::Labware)`), and the children of any other location.
_cached_wells(loc::Labware) = prod(shape(loc)) == 0 ? Location[] : wells(loc)
_cached_children(loc::Labware) = loc
_cached_children(loc::Location) = children(loc)

function cache_children(loc::Location,ledger_id::Integer,time::DateTime=Dates.now())
    child_set_id=cache_children_helper(_cached_children(loc))
    upload_time=db_time(time)
    execute_db("INSERT INTO CachedDescendants(LocationID,ChildSetID,LedgerID,Time) Values(?,?,?,?)",
        (location_id(loc),child_set_id,ledger_id,upload_time))
    return nothing
end




function get_child_set_id(c)
    ids=location_id.(c)
    id=query_db("SELECT ID FROM CachedChildSets WHERE ChildSetHash = ?",(hash_bytes(ids),)) # search to see if attribute set is in the database
    if nrow(id)==1
        return id[1,1]
    else
        return nothing

    end
end



function cache_children_helper(c::Matrix{<:Location})
    loc_ids=location_id.(c)
id=get_child_set_id(c)
if isnothing(id)
    execute_db("INSERT OR IGNORE INTO CachedChildSets(ChildSetHash) Values(?)",(hash_bytes(loc_ids),))
    id=get_child_set_id(c)
    rows,cols=size(c)
    for col in 1:cols
        for row in 1:rows
            execute_db("INSERT OR IGNORE INTO CachedChildren(CachedChildSetID,ChildID,RowIdx,ColIdx) Values(?,?,?,?)",
                (id,location_id(c[row,col]),row,col))
        end
    end
end
return id
end

function cache_children_helper(c::Vector{<:Location})
    loc_ids=location_id.(c)
    id=get_child_set_id(c)
    if isnothing(id)
        execute_db("INSERT OR IGNORE INTO CachedChildSets(ChildSetHash) Values(?)",(hash_bytes(loc_ids),))
        id=get_child_set_id(c)
        for child in c
            execute_db("INSERT OR IGNORE INTO CachedChildren(CachedChildSetID,ChildID) Values(?,?)",(id,location_id(child)))
        end
    end
    return id
end

cache_children_helper(loc::Labware) = _cache_labware_children(loc,_cached_wells(loc),Location[c for c in children(loc) if !(c isa Well)])

# A labware with no occupants is cached as its wells alone. Occupants are recorded after the wells in the order
# the labware holds them, each with its slot and placement, and the child set is identified by all of it.
function _cache_labware_children(loc::Labware,ws,occupants::Vector{Location})
    isempty(occupants) && return cache_children_helper(ws)
    key=(location_id.(ws),[(location_id(c),_placement_values(c)...) for c in occupants])
    h=hash_bytes(key)
    existing=query_db("SELECT ID FROM CachedChildSets WHERE ChildSetHash = ?",(h,))
    nrow(existing)==1 && return existing[1,1]
    execute_db("INSERT OR IGNORE INTO CachedChildSets(ChildSetHash) Values(?)",(h,))
    id=query_db("SELECT ID FROM CachedChildSets WHERE ChildSetHash = ?",(h,))[1,1]
    if ws isa Matrix
        rows,cols=size(ws)
        for col in 1:cols, row in 1:rows
            execute_db("INSERT OR IGNORE INTO CachedChildren(CachedChildSetID,ChildID,RowIdx,ColIdx) Values(?,?,?,?)",
                (id,location_id(ws[row,col]),row,col))
        end
    end
    for c in occupants
        execute_db("INSERT OR IGNORE INTO CachedChildren(CachedChildSetID,ChildID,Slot,AnchorRow,AnchorCol,Rotation,StackEnd) Values(?,?,?,?,?,?,?)",
            (id,location_id(c),_placement_values(c)...))
    end
    return id
end

function cache_children_helper(c::Tuple{})
    loc_ids=location_id.(c)
    id=get_child_set_id(c)
    if isnothing(id)
        execute_db("INSERT OR IGNORE INTO CachedChildSets(ChildSetHash) Values(?)",(hash_bytes(loc_ids),))
        id=get_child_set_id(c)
        for child in c
            execute_db("INSERT OR IGNORE INTO CachedChildren(CachedChildSetID,ChildID) Values(?,?)",(id,location_id(child)))
        end
    end
    return id
end


function cache_contents(loc::Well,ledger_id::Integer,time::DateTime=Dates.now())
    stock_id=cache(stock(loc))
    upload_time=db_time(time)
    execute_db("INSERT OR IGNORE INTO CachedContents(LocationID,StockID,LedgerID,Time,IsSterile) Values(?,?,?,?,?)",
        (location_id(loc),stock_id,ledger_id,upload_time,Int(loc.sterile)))
    return nothing
end



function get_stock_id(s::Stock)
    id=query_db("SELECT ID FROM CachedStocks WHERE StockHash = ?",(hash_bytes(s),)) # search to see if stock is in the database
    if nrow(id)==1
        return id[1,1]
    else
        return nothing

    end
end



function cache(s::Stock)
    id=get_stock_id(s)
    if isnothing(id)
        execute_db("INSERT OR IGNORE INTO CachedStocks(StockHash) Values(?)",(hash_bytes(s),)) # upload the hash as a new id
        id=get_stock_id(s)
        sols=solids(s)
        for solid in reagents(sols)
            sol_id=get_component_id(solid)
            quant=sols[solid]
            execute_db("INSERT OR IGNORE INTO CachedComponents(StockID,ComponentID,Quantity,Unit) Values(?,?,?,?)",
                (id,sol_id,Float64(ustrip(quant)),string(unit(quant))))
        end
        liqs=liquids(s)
        for liquid in reagents(liqs)
            liq_id=get_component_id(liquid)
            quant=liqs[liquid]
            execute_db("INSERT OR IGNORE INTO CachedComponents(StockID,ComponentID,Quantity,Unit) Values(?,?,?,?)",
                (id,liq_id,Float64(ustrip(quant)),string(unit(quant))))
        end
        orgs=organisms(s)
        for org in reagents(orgs)
            org_id=get_component_id(org)  # uploads a new organism if necessary
            quant=orgs[org]
            execute_db("INSERT OR IGNORE INTO CachedComponents(StockID,ComponentID,Quantity,Unit) Values(?,?,?,?)",
                (id,org_id,Float64(ustrip(quant)),string(unit(quant))))
        end
        return id

    else
        return id
    end

end

function cache_environment(loc::Location,ledger_id::Integer,time::DateTime=Dates.now())
    attr_set_id=cache(attributes(loc))
    upload_time=db_time(time)
    execute_db("INSERT INTO CachedEnvironments(LocationID,AttributeSetID,LedgerID,Time) Values(?,?,?,?)",
        (location_id(loc),attr_set_id,ledger_id,upload_time))
    return nothing
end



function get_attribute_set_id(a::AttributeDict)
    id=query_db("SELECT ID FROM CachedAttributeSets WHERE AttributeSetHash = ?",(hash_bytes(a),)) # search to see if attribute set is in the database
    if nrow(id)==1
        return id[1,1]
    else
        return nothing

    end
end




function cache(a::AttributeDict)
    id=get_attribute_set_id(a)
    if isnothing(id)
        execute_db("INSERT OR IGNORE INTO CachedAttributeSets(AttributeSetHash) Values(?)",(hash_bytes(a),)) # upload the hash as a new id
        id=get_attribute_set_id(a)
        attrs=collect(keys(a))
        for attr in attrs
            upload_attribute(a[attr])
            # an attribute without a value is stored as the events store it: no value, the unit of the attribute
            raw=CHESSCore.value(a[attr])
            if ismissing(raw) || isunknown(raw)
                execute_db("INSERT OR IGNORE INTO CachedAttributes(AttributeSetID,AttributeID,Value,Unit) Values(?,?,?,?)",
                    (id,string(attr),missing,string(attribute_unit(a[attr]))))
            else
                val=quantity(a[attr])
                execute_db("INSERT OR IGNORE INTO CachedAttributes(AttributeSetID,AttributeID,Value,Unit) Values(?,?,?,?)",
                    (id,string(attr),ustrip(val),string(unit(val))))
            end
        end
    end
    return id
end


function cache_lock_activity(loc::Location,ledger_id::Integer,time::DateTime=Dates.now())
    upload_time=db_time(time)
    execute_db("INSERT INTO CachedLockActivity(LocationID,IsLocked,IsActive,LedgerID,Time) Values(?,?,?,?,?)",
        (location_id(loc),is_locked(loc),is_active(loc),ledger_id,upload_time))
    return nothing
end
