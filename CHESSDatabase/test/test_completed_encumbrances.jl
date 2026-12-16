# A completed planned operation is not replayed: once an operation on the ledger completes an encumbrance
# (`upload_encumbrance_completion`), reconstructions with `encumbrances=true` take the operation from the ledger only.
# Each block uses a database of its own.

ce_liquid(w,s...;kw...) = get(liquids(stock(reconstruct_contents(location_id(w),s...;kw...))),rgt"water",0u"mL")
ce_fresh(x) = reconstruct_location(location_id(x))
ce_protocol(name="ce") = upload_protocol(upload_experiment(name,"Ben"),name)
ce_complete(e,lid) = CHESSDatabase.upload_encumbrance_completion(e,lid)

# every planned history gives, at every slot, what the reconstruction with planned operations gives
function ce_history_agrees(loc,facet,oracle)
    h = reconstruct_history(location_id(loc),facet;from=0,encumbrances=true)
    start = isempty(h.SequenceID) ? 0 : h.SequenceID[1]
    for s in start:get_last_sequence_id()
        isequal(history_value_at(h,s),oracle(location_id(loc),s)) || return false
    end
    return true
end

function ce_contents_history_agrees(w)
    h = reconstruct_history(location_id(w),:contents;from=0,encumbrances=true)
    for s in 0:get_last_sequence_id()
        v = history_value_at(h,s)
        v = ismissing(v) ? Empty() : v
        want = stock(reconstruct_contents(location_id(w),s;encumbrances=true))
        (v isa Empty && want isa Empty) || (!(v isa Empty) && !(want isa Empty) && isapprox(v,want;rtol=1e-9)) || return false
    end
    return true
end

function ce_transfer_setup()
    src = generate_location(Bottle1L,"ce src")[1,1]
    dst = generate_location(Bottle1L,"ce dst")[1,1]
    observe(src,rgt"water",100u"mL")
    p = ce_protocol()
    e = encumber(p,transfer!,ce_fresh(src),ce_fresh(dst),80u"mL")
    return src,dst,p,e
end

@testset "completed encumbrance: a transfer done as planned counts once" begin
    with_scratch_db() do _
        src,dst,_,e = ce_transfer_setup()
        planned_at = get_last_sequence_id()
        @test ce_liquid(src;encumbrances=true) ≈ 20u"mL"

        lid = upload(transfer!,ce_fresh(src),ce_fresh(dst),80u"mL")
        # recorded but not yet paired: the plan still applies and the source cannot supply both
        @test_throws CHESSDatabase.UnfilledDrawError ce_liquid(src;encumbrances=true)
        ce_complete(e,lid)
        for w in (src,dst)
            @test ce_liquid(w;encumbrances=true) ≈ ce_liquid(w)
        end
        @test ce_liquid(src;encumbrances=true) ≈ 20u"mL"
        @test ce_liquid(dst;encumbrances=true) ≈ 80u"mL"
        # the batched and whole-location reconstructions agree
        @test get(liquids(stock(reconstruct_location(location_id(dst);encumbrances=true))),rgt"water",0u"mL") ≈ 80u"mL"
        # before the completing operation the plan still shows
        @test ce_liquid(dst,planned_at;encumbrances=true) ≈ 80u"mL"
        @test ce_liquid(dst,planned_at) ≈ 0u"mL"
        @test ce_contents_history_agrees(src)
        @test ce_contents_history_agrees(dst)
        # a later cache does not bring the plan back
        cache(ce_fresh(src)); cache(ce_fresh(dst))
        @test ce_liquid(src;encumbrances=true) ≈ 20u"mL"
        @test ce_liquid(dst;encumbrances=true) ≈ 80u"mL"
    end
end

@testset "completed encumbrance: done differently lifts the whole plan, voiding reinstates it" begin
    with_scratch_db() do _
        src,dst,p,e = ce_transfer_setup()
        lid = upload(transfer!,ce_fresh(src),ce_fresh(dst),40u"mL")
        ce_complete(e,lid)
        @test ce_liquid(src;encumbrances=true) ≈ 60u"mL"
        @test ce_liquid(dst;encumbrances=true) ≈ 40u"mL"
        @test ce_contents_history_agrees(dst)

        update(void!;replace=get_sequence_id(lid))
        @test ce_liquid(src;encumbrances=true) ≈ 20u"mL"
        @test ce_liquid(dst;encumbrances=true) ≈ 80u"mL"
        @test ce_contents_history_agrees(dst)
    end
end

@testset "completed encumbrance: the other planned operations still apply" begin
    with_scratch_db() do _
        src,dst,p,e = ce_transfer_setup()
        encumber(p,transfer!,ce_fresh(src),ce_fresh(dst),5u"mL")
        ce_complete(e,upload(transfer!,ce_fresh(src),ce_fresh(dst),80u"mL"))
        @test ce_liquid(src;encumbrances=true) ≈ 15u"mL"
        @test ce_liquid(dst;encumbrances=true) ≈ 85u"mL"
    end
end

@testset "completed encumbrance: a planned draw through an intermediate well" begin
    with_scratch_db() do _
        src,mid,p,e1 = ce_transfer_setup()
        dst = generate_location(Bottle1L,"ce end")[1,1]
        m = ce_fresh(mid)
        deposit!(m,80u"mL"*rgt"water") # as the planned transfer leaves it
        e2 = encumber(p,transfer!,m,ce_fresh(dst),30u"mL")
        planned_at = get_last_sequence_id()
        ce_complete(e1,upload(transfer!,ce_fresh(src),ce_fresh(mid),80u"mL"))
        ce_complete(e2,upload(transfer!,ce_fresh(mid),ce_fresh(dst),30u"mL"))
        for w in (src,mid,dst)
            @test ce_liquid(w;encumbrances=true) ≈ ce_liquid(w)
            @test ce_contents_history_agrees(w)
        end
        @test ce_liquid(dst,planned_at;encumbrances=true) ≈ 30u"mL"
    end
end

@testset "completed encumbrance: moves, locks, activity, attributes and observations" begin
    with_scratch_db() do _
        room_a = generate_location("ce room a")
        room_b = generate_location("ce room b")
        room_c = generate_location("ce room c")
        plate = generate_location(WP96,"ce plate")
        well = plate[1,1]
        upload(move_into!,room_a,plate)
        p = ce_protocol()
        e_move = encumber(p,move_into!,ce_fresh(room_b),ce_fresh(plate))
        e_lock = encumber(p,lock!,ce_fresh(plate))
        e_activity = encumber(p,toggle_activity!,ce_fresh(well))
        e_attribute = encumber(p,set_attribute!,ce_fresh(room_a),Humidity(70u"percent"))
        e_observe = encumber(p,observe!,ce_fresh(well),rgt"water",150u"µL")
        planned_at = get_last_sequence_id()

        parent_id(id,s...) = location_id(CHESSCore.parent(reconstruct_parent(id,s...;encumbrances=true)))
        locked(id,s...) = CHESSCore.is_locked(reconstruct_lock(id,s...;encumbrances=true))
        active(id,s...) = CHESSCore.is_active(reconstruct_activity(id,s...;encumbrances=true))
        humidity(s...) = ustrip(uconvert(u"percent",CHESSCore.quantity(only(values(CHESSCore.attributes(reconstruct_attributes(location_id(room_a),s...;encumbrances=true)))))))

        @test parent_id(location_id(plate)) == location_id(room_b)
        @test locked(location_id(plate))
        @test !active(location_id(well))
        @test humidity() ≈ 70
        @test ce_liquid(well;encumbrances=true) ≈ 150u"µL"

        # each is done, differently from the plan where that is possible
        ce_complete(e_move,upload(move_into!,ce_fresh(room_c),ce_fresh(plate)))
        ce_complete(e_lock,upload(unlock!,ce_fresh(plate)))
        ce_complete(e_activity,upload(activate!,ce_fresh(well)))
        ce_complete(e_attribute,upload(set_attribute!,ce_fresh(room_a),Humidity(40u"percent")))
        ce_complete(e_observe,observe(ce_fresh(well),rgt"water",90u"µL"))

        @test parent_id(location_id(plate)) == location_id(room_c)
        @test !locked(location_id(plate))
        @test active(location_id(well))
        @test humidity() ≈ 40
        @test ce_liquid(well;encumbrances=true) ≈ 90u"µL"
        @test location_id(well) in location_id.(vec(children(reconstruct_children(location_id(plate);encumbrances=true))))
        @test !(location_id(plate) in location_id.(children(reconstruct_children(location_id(room_b);encumbrances=true))))
        @test location_id(plate) in location_id.(children(reconstruct_children(location_id(room_c);encumbrances=true)))

        # before the completing operations the plan still shows
        @test parent_id(location_id(plate),planned_at) == location_id(room_b)
        @test locked(location_id(plate),planned_at)
        @test !active(location_id(well),planned_at)
        @test humidity(planned_at) ≈ 70

        @test ce_history_agrees(plate,:parent,(id,s)->parent_id(id,s))
        @test ce_history_agrees(plate,:locked,(id,s)->locked(id,s))
        @test ce_history_agrees(well,:active,(id,s)->active(id,s))
        @test ce_contents_history_agrees(well)
    end
end
