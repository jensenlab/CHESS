# Voiding an operation: a revision of its slot that reconstructions skip. Every location is new (prefixed `vd`).

vd_water(w) = liquids(stock(reconstruct_contents(location_id(w))))[rgt"water"]

vd_src = commit_location!(build_location(Bottle1L,"vd src"))
vd_mid = generate_location(Bottle1L,"vd mid")[1,1]
vd_end = generate_location(Bottle1L,"vd end")[1,1]
observe(vd_src[1,1],rgt"water",500u"mL")
vd_l1 = upload(discard!,vd_src[1,1],100u"mL")
vd_l2 = upload(transfer!,vd_src[1,1],vd_mid,100u"mL")
vd_l3 = upload(transfer!,vd_mid,vd_end,40u"mL")
vd_s1,vd_s2,vd_s3 = get_sequence_id.((vd_l1,vd_l2,vd_l3))

@testset "void!: skipped by reconstruction, kept by earlier views" begin
    @test vd_water(vd_src[1,1]) ≈ 300u"mL"
    before_time = Dates.now(); sleep(0.05)
    before_seq = get_last_sequence_id()
    ledger_id = update(void!;replace=vd_s1)
    @test isa_void(ledger_id)
    @test voided_ledger_id(ledger_id) == vd_l1
    @test !isa_void(vd_l1)
    @test get_sequence_id(ledger_id) == vd_s1
    @test vd_s1 in voided_slots()
    @test !(vd_s1 in voided_slots(before_time))
    @test vd_water(vd_src[1,1]) ≈ 400u"mL"
    @test liquids(stock(reconstruct_contents(location_id(vd_src[1,1]),before_seq,before_time)))[rgt"water"] ≈ 300u"mL"
    # the next replay does not depend on a cache written before the void
    execute_db("DELETE FROM CachedContents WHERE LocationID = ?",(location_id(vd_src[1,1]),))
    @test vd_water(vd_src[1,1]) ≈ 400u"mL"
    @test get_last_sequence_id() == vd_s3
end

@testset "void!: refused when it cannot apply" begin
    n = nrow(query_db("SELECT 1 FROM Voids"))
    @test_throws Exception update(void!;replace=vd_s1)         # already void
    @test_throws Exception upload(void!)                       # nothing to revise
    @test_throws Exception update(void!;insert=vd_s2)
    @test_throws Exception update(void!;replace=get_last_sequence_id()+5)
    @test_throws Exception update(void!;replace=vd_s2)         # vd_mid would be short of the 40 mL moved onward
    @test nrow(query_db("SELECT 1 FROM Voids")) == n
    @test vd_water(vd_mid) ≈ 60u"mL"
    @test vd_water(vd_end) ≈ 40u"mL"
end

@testset "void!: removes a transfer and what followed from it" begin
    update(void!;replace=vd_s3)
    @test vd_water(vd_mid) ≈ 100u"mL"
    update(void!;replace=vd_s2)
    @test sort(voided_slots()) == [vd_s1,vd_s2,vd_s3]
    @test vd_water(vd_src[1,1]) ≈ 500u"mL"
end

@testset "void!: restoring with an operation of the same kind" begin
    @test_throws Exception update(transfer!,vd_src[1,1],vd_mid,100u"mL";replace=vd_s1) # a discard was voided
    update(discard!,vd_src[1,1],25u"mL";replace=vd_s1)
    @test !(vd_s1 in voided_slots())
    @test vd_water(vd_src[1,1]) ≈ 475u"mL"
    update(transfer!,vd_src[1,1],vd_mid,100u"mL";replace=vd_s2)
    update(transfer!,vd_mid,vd_end,40u"mL";replace=vd_s3)
    @test vd_water(vd_src[1,1]) ≈ 375u"mL"
    @test vd_water(vd_mid) ≈ 60u"mL"
    @test vd_water(vd_end) ≈ 40u"mL"
    @test isempty(voided_slots())
end

@testset "void!: movements" begin
    room = generate_location(Room,"vd room")
    bottle = generate_location(Bottle1L,"vd bottle")
    l = upload(move_into!,room,bottle)
    @test location_id(CHESSCore.parent(reconstruct_parent(location_id(bottle)))) == location_id(room)
    update(void!;replace=get_sequence_id(l))
    @test isnothing(CHESSCore.parent(reconstruct_parent(location_id(bottle))))
    @test !(location_id(bottle) in location_id.(children(reconstruct_children(location_id(room)))))
end

@testset "void!: a slot of several operations is voided whole" begin
    inc = generate_location(Room,"vd incubator")
    l = upload_tick((set_attribute!,inc,Temperature(30u"°C")),(set_attribute!,inc,Humidity(50u"percent")))
    seq = get_sequence_id(l)
    update(void!;replace=seq)
    @test seq in voided_slots()
    @test_throws Exception update(set_attribute!,inc,Temperature(31u"°C");replace=seq) # would drop the humidity
    update_tick((set_attribute!,inc,Temperature(31u"°C")),(set_attribute!,inc,Humidity(60u"percent"));replace=seq)
    @test !(seq in voided_slots())
end

@testset "void!: a database made before voids existed gains the table" begin
    with_scratch_db() do path
        execute_db("DROP TABLE Voids")
        connect_SQLite(path)
        @test CHESSDatabase._table_exists("Voids")
        @test isempty(voided_slots())
    end
end
