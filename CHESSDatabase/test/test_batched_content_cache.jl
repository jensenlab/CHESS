# The batched cache fetch behind bulk `reconstruct_contents` (`_fetch_content_caches`) must choose, for every well, what
# the one-well `_fetch_content_cache` chooses: the same stock, foot and sterile flag, `nothing` for a well without a
# cache and `Empty()` for a cache of nothing. Every location is new (prefixed `bc`).

import CHESSDatabase: _fetch_content_cache, _fetch_content_caches, _global_id_chunk, reconstruction_mode

bc_room = generate_location(Room,"bc room")
bc_bottle(name) = (b = generate_location(Bottle1L,name); upload(move_into!,bc_room,b); b[1,1])
bc_wait() = sleep(0.05)   # the database keeps time to the millisecond

bc_a, bc_b, bc_c, bc_d, bc_e, bc_f = (bc_bottle("bc $n") for n in ("a","b","c","d","e","f"))

# a: sterile water; b: water cached twice, with a transfer between the caches; c, d: targets of planned transfers
deposit!(bc_a,500u"mL"*rgt"water"); bc_a.sterile = true; cache(bc_a)
deposit!(bc_b,100u"mL"*rgt"water"); cache(bc_b)
bc_t_early = (bc_wait(); Dates.now())
bc_seq_early = get_last_sequence_id()
bc_wait()
upload(transfer!,bc_a,bc_b,50u"mL")
deposit!(bc_b,10u"g"*rgt"paba"); cache(bc_b)    # a newer cache, with a solid and no sterile flag
bc_seq_mid = get_last_sequence_id()
bc_t_mid = (bc_wait(); Dates.now())
bc_wait()
bc_a.sterile = false; cache(bc_a)               # the newest cache of a is not sterile
# c: no cache at all; e: a cache of nothing (the one `generate_location` writes)
execute_db("DELETE FROM CachedContents WHERE LocationID = ?",(location_id(bc_c),))

# planned transfers: one protocol is enforced, one is not. A planned cache is written for each well they touch.
bc_exp = upload_experiment("bc batched cache","Ben")
bc_p_on = upload_protocol(bc_exp,"bc enforced")
bc_p_off = upload_protocol(bc_exp,"bc unenforced";enforce=false)
bc_e1 = encumber(bc_p_on,transfer!,bc_a,bc_d,20u"mL")
bc_a.sterile = true; bc_d.sterile = true
CHESSDatabase.encumber_cache(bc_e1,bc_a); CHESSDatabase.encumber_cache(bc_e1,bc_d)
bc_e2 = encumber(bc_p_on,transfer!,bc_a,bc_d,5u"mL")   # a later planned cache of d, not sterile: the highest encumbrance wins
bc_d.sterile = false
CHESSDatabase.encumber_cache(bc_e2,bc_d)
bc_e3 = encumber(bc_p_off,transfer!,bc_b,bc_e,5u"mL")
CHESSDatabase.encumber_cache(bc_e3,bc_b); CHESSDatabase.encumber_cache(bc_e3,bc_e)
bc_seq_last = get_last_sequence_id()

bc_plate = generate_location(WP96,"bc plate")
upload(move_into!,bc_room,bc_plate)
bc_wells = [bc_a,bc_b,bc_c,bc_d,bc_e,bc_f]
bc_ids = Int.(location_id.([bc_wells;bc_room;bc_plate]))   # a room and a plate are not wells and have no content caches
bc_ids_shuffled = [bc_ids[end:-1:1]; bc_ids[1:3]]          # in another order, with repeats

bc_same(x,y) = x[2] == y[2] && x[3] == y[3] && (x[1] === nothing ? y[1] === nothing : (y[1] !== nothing && x[1] == y[1]))

function bc_agree(ids,starting,ending,time;encumbrances)
    batched = _fetch_content_caches(ids,starting,ending,time;encumbrances=encumbrances)
    all(bc_same(batched[Int(id)],_fetch_content_cache(Int(id),starting,ending,time;encumbrances=encumbrances)) for id in ids)
end

@testset "batched content caches: the fixture holds what the cases need" begin
    @test nrow(query_db("SELECT 1 FROM EncumberedCachedContents WHERE LocationID IN (?,?,?,?)",location_id.((bc_a,bc_b,bc_d,bc_e)))) == 5
    @test _fetch_content_cache(location_id(bc_c),0,bc_seq_last,Dates.now())[1] === nothing
    @test _fetch_content_cache(location_id(bc_f),0,bc_seq_last,Dates.now())[1] isa Empty
    @test _fetch_content_cache(location_id(bc_a),0,bc_seq_last,Dates.now())[3] == false
    @test _fetch_content_cache(location_id(bc_a),0,bc_seq_early,Dates.now())[3] == true
    @test _fetch_content_cache(location_id(bc_a),0,bc_seq_last,Dates.now();encumbrances=true)[3] == true   # a planned cache
    @test _fetch_content_cache(location_id(bc_d),0,bc_seq_last,Dates.now();encumbrances=true)[3] == false
end

@testset "batched content caches equal the per-well fetch" begin
    now_ = Dates.now()
    windows = ((0,bc_seq_last),(0,bc_seq_early),(0,bc_seq_mid),(0,0),(bc_seq_early,bc_seq_last),(bc_seq_mid+1,bc_seq_last))
    for enc in (false,true), (a,b) in windows, t in (now_,bc_t_mid,bc_t_early)
        @test bc_agree(bc_ids,a,b,t;encumbrances=enc)
    end
    @test bc_agree(bc_ids_shuffled,0,bc_seq_last,now_;encumbrances=true)
    @test bc_agree(bc_ids_shuffled,0,bc_seq_last,now_;encumbrances=false)
end

@testset "batched content caches: the choices themselves" begin
    now_ = Dates.now()
    got = _fetch_content_caches(bc_ids,0,bc_seq_last,now_)
    @test got[Int(location_id(bc_c))] == (nothing,0,false)
    @test got[Int(location_id(bc_f))][1] isa Empty && got[Int(location_id(bc_f))][3] == false
    @test got[Int(location_id(bc_room))] == (nothing,0,false)
    @test got[Int(location_id(bc_plate))] == (nothing,0,false)
    @test CHESSCore.quantity(got[Int(location_id(bc_a))][1]) ≈ 450u"mL"
    @test got[Int(location_id(bc_a))][3] == false                  # the newest cache is not sterile
    @test _fetch_content_caches(bc_ids,0,bc_seq_early,now_)[Int(location_id(bc_a))][3] == true
    @test !(got[Int(location_id(bc_b))][1] isa Empty) && got[Int(location_id(bc_b))][2] == bc_seq_mid
    # the planned cache wins over the recorded ones, and an unenforced protocol's does not exist
    planned = _fetch_content_caches(bc_ids,0,bc_seq_last,now_;encumbrances=true)
    @test planned[Int(location_id(bc_d))][2] == 0 && !(planned[Int(location_id(bc_d))][1] isa Empty)
    @test planned[Int(location_id(bc_e))] == got[Int(location_id(bc_e))]
end

@testset "batched content caches: wells sharing a stock do not share an object" begin
    w1, w2 = bc_bottle("bc share 1"), bc_bottle("bc share 2")
    for w in (w1,w2); deposit!(w,25u"mL"*rgt"water"); cache(w); end
    got = _fetch_content_caches(Int.(location_id.([w1,w2])),0,get_last_sequence_id(),Dates.now())
    s1, s2 = got[Int(location_id(w1))][1], got[Int(location_id(w2))][1]
    @test s1 == s2 && !(s1 === s2)
end

@testset "batched content caches: chunks, the legacy mode and no wells" begin
    now_ = Dates.now()
    plates = [generate_location(WP96,"bc chunk plate $i") for i in 1:6]   # more than 500 wells: several chunks of the local query
    ids = Int.(location_id.(reduce(vcat,[vec(children(p)) for p in plates])))
    @test length(ids) > 500
    @test bc_agree([ids;bc_ids],0,get_last_sequence_id(),now_;encumbrances=false)
    old = _global_id_chunk[]
    _global_id_chunk[] = 7
    try
        @test bc_agree(bc_ids,0,bc_seq_last,now_;encumbrances=true)
        @test bc_agree([ids[1:40];bc_ids],0,get_last_sequence_id(),now_;encumbrances=true)
    finally
        _global_id_chunk[] = old
    end
    oldmode = reconstruction_mode[]
    reconstruction_mode[] = :legacy
    try
        @test bc_agree(bc_ids,0,bc_seq_last,now_;encumbrances=false)
    finally
        reconstruction_mode[] = oldmode
    end
    @test isempty(_fetch_content_caches(Int[],0,bc_seq_last,now_))
    @test isempty(_fetch_content_caches(Int[],0,bc_seq_last,now_;encumbrances=true))
end

@testset "bulk reconstruct_contents equals the legacy per-well fetch" begin
    for enc in (false,true), max_cache in (bc_seq_last,bc_seq_mid,0)
        batched = reconstruct_contents(bc_ids,bc_seq_last,Dates.now(),max_cache;encumbrances=enc)
        reconstruction_mode[] = :legacy
        legacy = try reconstruct_contents(bc_ids,bc_seq_last,Dates.now(),max_cache;encumbrances=enc) finally reconstruction_mode[] = :local end
        @test length(batched) == length(legacy)
        for (x,y) in zip(batched,legacy)
            @test location_id(x) == location_id(y)
            x isa CHESSCore.Well || continue
            @test CHESSCore.stock(x) == CHESSCore.stock(y) && x.sterile == y.sterile
        end
    end
end
