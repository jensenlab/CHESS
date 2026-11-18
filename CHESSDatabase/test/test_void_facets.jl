# Voiding observations, locks, activity and barcode events, and how a void interacts with the untraced lot,
# forward tracing and encumbrance completion. Every location is new (prefixed `vf`).
# Included after test_bulk.jl: the ledger rows added here would push test_bulk's default plan under its threshold.

vf_water(w) = liquids(stock(reconstruct_contents(location_id(w))))[rgt"water"]
vf_locked(l,args...) = is_locked(reconstruct_lock(location_id(l),args...))
vf_active(l,args...) = is_active(reconstruct_activity(location_id(l),args...))
vf_parent(l,args...) = CHESSCore.parent(reconstruct_parent(location_id(l),args...))
vf_share(t,component,lot) = only(filter(r->r.Component==component && isequal(r.Lot,lot),eachrow(t))).Quantity
# delete the caches written after ledger entry `since`; the ones written when a location was created stay,
# because a reconstruction has to start from them
vf_clear_caches!(since) = foreach(t->execute_db("DELETE FROM $t WHERE LedgerID > ?",(since,)),("CachedContents","CachedLockActivity","CachedAncestors","CachedDescendants","CachedEnvironments"))

# the sequence ID and time to hand to an as-of view taken now
function vf_mark()
    mark = (get_last_sequence_id(),Dates.now())
    sleep(0.05) # later writes get a time after the mark
    return mark
end

@testset "void!: component observations" begin
    src = generate_location(Bottle1L,"vf obs src")[1,1]
    dst = generate_location(Bottle1L,"vf obs dst")[1,1]
    since = get_last_ledger_id()
    o1 = observe(src,rgt"water",500u"mL")
    t1 = upload(transfer!,src,dst,100u"mL")
    @test vf_water(src) ≈ 400u"mL"

    # the transfer draws on what the observation stated
    n = nrow(query_db("SELECT 1 FROM Voids"))
    @test_throws Exception update(void!;replace=get_sequence_id(o1))
    @test nrow(query_db("SELECT 1 FROM Voids")) == n
    @test vf_water(src) ≈ 400u"mL"

    # an observation that corrects the history can be withdrawn: the history is what it was before
    o2 = observe(src,rgt"water",450u"mL")
    @test vf_water(src) ≈ 450u"mL"
    before = vf_mark()
    update(void!;replace=get_sequence_id(o2))
    @test isa_void(CHESSDatabase.get_all_ledger_ids(get_sequence_id(o2))[end])
    @test vf_water(src) ≈ 400u"mL"
    @test liquids(stock(reconstruct_contents(location_id(src),before...)))[rgt"water"] ≈ 450u"mL"
    vf_clear_caches!(since)
    @test vf_water(src) ≈ 400u"mL"
    @test liquids(stock(reconstruct_contents(location_id(src),before...)))[rgt"water"] ≈ 450u"mL"

    # an un-void restores it
    update(observe!,src,rgt"water",450u"mL";replace=get_sequence_id(o2))
    @test vf_water(src) ≈ 450u"mL"
    @test_throws Exception update(set_attribute!,src,Temperature(30u"°C");replace=get_sequence_id(o2)) # another kind
end

@testset "void!: a cache written before the void does not survive it" begin
    src = generate_location(Bottle1L,"vf cache src")[1,1]
    since = get_last_ledger_id()
    observe(src,rgt"water",300u"mL")
    o = observe(src,rgt"water",350u"mL")
    cache(src)
    @test vf_water(src) ≈ 350u"mL"
    update(void!;replace=get_sequence_id(o))
    @test vf_water(src) ≈ 300u"mL"
    vf_clear_caches!(since)
    @test vf_water(src) ≈ 300u"mL"
end

@testset "void!: lock, activity, parent and attribute observations" begin
    room = generate_location(Room,"vf obs room")
    plate = generate_location(WP96,"vf obs plate")
    since = get_last_ledger_id()
    before = vf_mark()

    ol = observe(plate,:locked,true)
    oa = observe(plate,:active,false)
    op = observe(plate,room)
    oc = observe(room,Temperature(31u"°C"))
    @test vf_locked(plate) && !vf_active(plate) && location_id(vf_parent(plate)) == location_id(room)
    @test environment(reconstruct_environment(location_id(room)))[:Temperature] == Temperature(31u"°C")
    cache(plate); cache(room)
    after = vf_mark()

    foreach(o->update(void!;replace=get_sequence_id(o)),(ol,oa,op,oc))
    @test !vf_locked(plate) && vf_active(plate) && isnothing(vf_parent(plate))
    @test !haskey(environment(reconstruct_environment(location_id(room))),:Temperature)
    @test sort(voided_slots()) ⊇ sort(get_sequence_id.([ol,oa,op,oc]))

    # views taken before the void keep the observations, and views before the observations never had them
    @test vf_locked(plate,after...) && !vf_active(plate,after...) && location_id(vf_parent(plate,after...)) == location_id(room)
    @test !vf_locked(plate,before...) && vf_active(plate,before...) && isnothing(vf_parent(plate,before...))
    @test !(get_sequence_id(ol) in voided_slots(after[2]))

    vf_clear_caches!(since)
    @test !vf_locked(plate) && vf_active(plate) && isnothing(vf_parent(plate))
    @test vf_locked(plate,after...) && !vf_active(plate,after...)

    update(observe!,plate,:locked,true;replace=get_sequence_id(ol))
    @test vf_locked(plate)
end

@testset "void!: a lot observation" begin
    bottle = generate_location(Bottle1L,"vf lot bottle")
    lot = Lot("Vf Supplier","VF-1","VFLOT1";quantity=1u"L")
    ol = observe(bottle,lot)
    @test reconstruct_lot(location_id(bottle)) == lot
    update(void!;replace=get_sequence_id(ol))
    @test isnothing(reconstruct_lot(location_id(bottle))) || ismissing(reconstruct_lot(location_id(bottle)))
    update(observe!,bottle,lot;replace=get_sequence_id(ol))
    @test reconstruct_lot(location_id(bottle)) == lot
end

@testset "void!: locks" begin
    room = generate_location(Room,"vf lock room")
    plate = generate_location(WP96,"vf lock plate")
    other = generate_location(WP96,"vf lock other plate")
    since = get_last_ledger_id()
    before = vf_mark()
    l1 = upload(lock!,plate)
    cache(plate)
    after = vf_mark()
    @test vf_locked(plate)

    update(void!;replace=get_sequence_id(l1))
    @test !vf_locked(plate)
    @test vf_locked(plate,after...) && !vf_locked(plate,before...)
    vf_clear_caches!(since)
    @test !vf_locked(plate)
    @test vf_locked(plate,after...)

    # Replay reconstructs the lock and the parent of a location separately, so it does not check that a
    # movement was made while its child was unlocked. Voiding an unlock that a later movement relied on is
    # accepted, and leaves a history in which a locked plate moved. Inserting a lock before a movement is
    # accepted the same way; this documents current behaviour and is not a statement of the intended one.
    update(lock!,plate;replace=get_sequence_id(l1))
    @test vf_locked(plate)
    l2 = upload(unlock!,plate)
    m = upload(move_into!,room,plate)
    @test !vf_locked(plate) && location_id(vf_parent(plate)) == location_id(room)
    update(void!;replace=get_sequence_id(l2))
    @test vf_locked(plate) && location_id(vf_parent(plate)) == location_id(room)
    vf_clear_caches!(since)
    @test vf_locked(plate) && location_id(vf_parent(plate)) == location_id(room)
    update(unlock!,plate;replace=get_sequence_id(l2))
    @test !vf_locked(plate)

    # the movement can be withdrawn on its own
    update(void!;replace=get_sequence_id(m))
    @test !vf_locked(plate) && isnothing(vf_parent(plate))
    # the in-memory plate still sits in the room, so the operation is replayed on a fresh reconstruction
    update(move_into!,reconstruct_location(location_id(room)),reconstruct_location(location_id(plate));replace=get_sequence_id(m))
    @test location_id(vf_parent(plate)) == location_id(room)

    # locking an unrelated plate is not affected by any of it
    @test !vf_locked(other)
end

@testset "void!: activity" begin
    plate = generate_location(WP96,"vf activity plate")
    since = get_last_ledger_id()
    before = vf_mark()
    a1 = upload(deactivate!,plate)
    a2 = upload(activate!,plate)
    a3 = upload(toggle_activity!,plate)
    cache(plate)
    after = vf_mark()
    @test !vf_active(plate)

    update(void!;replace=get_sequence_id(a3))
    @test vf_active(plate)
    update(void!;replace=get_sequence_id(a2))   # the activation was after the deactivation
    @test !vf_active(plate)
    update(void!;replace=get_sequence_id(a1))
    @test vf_active(plate)
    @test !vf_active(plate,after...) && vf_active(plate,before...)
    vf_clear_caches!(since)
    @test vf_active(plate) && !vf_active(plate,after...)

    update(deactivate!,plate;replace=get_sequence_id(a1))
    @test !vf_active(plate)
    @test_throws Exception update(lock!,plate;replace=get_sequence_id(a2)) # another kind
    update(activate!,plate;replace=get_sequence_id(a2))
    @test vf_active(plate)
end

@testset "void!: barcode events are not operations of a slot, so they are refused" begin
    plate = generate_location(WP96,"vf barcode plate")
    b = Barcode(string(UUIDs.uuid4()),"vf barcode"); upload_barcode(b)
    l = upload(assign_barcode!,b,plate)
    current() = query_db("SELECT LocationID FROM Barcodes WHERE Barcode = ?",(barcode(b),))[1,1]
    counts() = (nrow(query_db("SELECT 1 FROM Voids")),nrow(query_db("SELECT 1 FROM BarcodeEvents")),nrow(query_db("SELECT 1 FROM Ledger")))
    n = counts()
    @test_throws ErrorException update(void!;replace=get_sequence_id(l))
    @test counts() == n
    @test current() == location_id(plate)
    @test barcode_history(b).Kind == ["attach"]

    detach_barcode!(b)
    n = counts()
    @test_throws ErrorException update(void!;replace=get_sequence_id(get_last_ledger_id()))
    @test counts() == n
    @test ismissing(current())
    @test barcode_history(b).Kind == ["attach","detach"]
end

@testset "void!: an observation that credited the untraced lot, then trace_contents" begin
    lot = Lot("Vf Supplier","VF-2","VFLOT2";quantity=1u"L",cost=10.0)
    src = generate_location(Bottle1L,"vf untraced src")
    observe(src,lot)
    observe(src[1,1],rgt"water",500u"mL")
    well = generate_location(Bottle1L,"vf untraced well")[1,1]
    id = location_id(well)
    upload(transfer!,src[1,1],well,100u"mL")
    o = observe(well,rgt"water",150u"mL")
    before = vf_mark()
    @test vf_share(trace_contents(id),rgt"water",untraced_lot) ≈ 50u"mL"

    update(void!;replace=get_sequence_id(o))
    t = trace_contents(id)
    @test nrow(t) == 1
    @test vf_share(t,rgt"water",lot) ≈ 100u"mL"
    @test reconstruct_cost(id) ≈ 1.0

    # un-void, and an observation after it credits only what is still unaccounted for
    update(observe!,well,rgt"water",150u"mL";replace=get_sequence_id(o))
    @test vf_share(trace_contents(id),rgt"water",untraced_lot) ≈ 50u"mL"
    observe(well,rgt"water",160u"mL")
    t = trace_contents(id)
    @test vf_share(t,rgt"water",untraced_lot) ≈ 60u"mL"
    @test vf_share(t,rgt"water",lot) ≈ 100u"mL"

    # an observation made while the earlier one was void states what it saw; un-voiding the earlier one
    # does not change what the later one stated
    o2 = observe(well,rgt"water",200u"mL")
    update(void!;replace=get_sequence_id(o))
    t = trace_contents(id)
    @test vf_water(well) ≈ 200u"mL"
    @test vf_share(t,rgt"water",untraced_lot) ≈ 100u"mL"
    update(observe!,well,rgt"water",150u"mL";replace=get_sequence_id(o))
    t = trace_contents(id)
    @test vf_water(well) ≈ 200u"mL"
    @test vf_share(t,rgt"water",untraced_lot) ≈ 100u"mL"
    @test sum(t.Quantity) ≈ 200u"mL"
end

@testset "void!: a transfer, then trace_forward" begin
    lot = Lot("Vf Supplier","VF-3","VFLOT3";quantity=1u"L")
    src = generate_location(Bottle1L,"vf fwd src")
    observe(src,lot)
    observe(src[1,1],rgt"water",500u"mL")
    mid = generate_location(Bottle1L,"vf fwd mid")[1,1]
    far = generate_location(Bottle1L,"vf fwd far")[1,1]
    t1 = upload(transfer!,src[1,1],mid,100u"mL")
    t2 = upload(transfer!,mid,far,40u"mL")
    @test sort(trace_forward(lot).WellID) == sort(location_id.([src[1,1],mid,far]))

    update(void!;replace=get_sequence_id(t2))
    @test sort(trace_forward(lot).WellID) == sort(location_id.([src[1,1],mid]))
    @test nrow(trace_contents(location_id(far))) == 0
    @test vf_share(trace_contents(location_id(mid)),rgt"water",lot) ≈ 100u"mL"
    update(void!;replace=get_sequence_id(t1))
    @test trace_forward(lot).WellID == [location_id(src[1,1])]
    @test nrow(trace_contents(location_id(mid))) == 0

    update(transfer!,src[1,1],mid,100u"mL";replace=get_sequence_id(t1))
    update(transfer!,mid,far,40u"mL";replace=get_sequence_id(t2))
    @test sort(trace_forward(lot).WellID) == sort(location_id.([src[1,1],mid,far]))
    @test vf_share(trace_contents(location_id(far)),rgt"water",lot) ≈ 40u"mL"
end

@testset "encumbrance completion: voiding the completing operation reopens the encumbrance" begin
    src = generate_location(Bottle1L,"vf enc src")[1,1]
    dst = generate_location(Bottle1L,"vf enc dst")[1,1]
    observe(src,rgt"water",500u"mL")
    exp_id = upload_experiment("vf experiment","Vf")
    p_id = upload_protocol(exp_id,"vf protocol")
    e_id = encumber(p_id,transfer!,src,dst,10u"mL")
    other = encumber(p_id,transfer!,src,dst,5u"mL")
    @test !CHESSDatabase.get_encumbrance_completion([e_id]).IsComplete[1]

    t = upload(transfer!,src,dst,10u"mL")
    CHESSDatabase.upload_encumbrance_completion(e_id,t)
    @test CHESSDatabase.get_encumbrance_completion([e_id]).IsComplete[1]
    @test CHESSDatabase.get_protocol_status([p_id]).Complete == [1]

    update(void!;replace=get_sequence_id(t))
    done = CHESSDatabase.get_encumbrance_completion([e_id,other])
    @test done.IsComplete == [false,false]
    @test all(ismissing,done.LedgerID)
    @test CHESSDatabase.get_encumbrance_status(p_id).IsComplete == [false,false]
    @test CHESSDatabase.get_protocol_status([p_id]).Complete == [0]

    # restoring the operation completes the encumbrance again
    update(transfer!,src,dst,10u"mL";replace=get_sequence_id(t))
    @test CHESSDatabase.get_encumbrance_completion([e_id,other]).IsComplete == [true,false]
    @test CHESSDatabase.get_protocol_status([p_id]).Complete == [1]
end
