# The wells of a labware stay column by column through the database: ids are issued down each column, and a
# reconstructed, committed or released plate indexes like a new one. Every location is new (prefixed `wo`).

wo_names = [plate_namer(r,c) for r in 1:8, c in 1:12]

wo_room = generate_location("wo room")
wo_plate = generate_location(WP96,"wo plate")
upload(move_into!,wo_room,wo_plate)
wo_bottle = generate_location(Bottle1L,"wo bottle")
upload(move_into!,wo_room,wo_bottle)
deposit!(wo_bottle[1,1],100u"mL"*rgt"water"); cache(wo_bottle[1,1])
upload(transfer!,wo_bottle[1,1],wo_plate[2,1],10u"µL")   # B1
upload(transfer!,wo_bottle[1,1],wo_plate[1,2],20u"µL")   # A2

wo_check(p) = children(p) isa Matrix && size(children(p)) == (8,12) && name.(children(p)) == wo_names &&
    location_id.(children(p)) == location_id.(wells(p))

@testset "well order through the database" begin
    @test wo_check(wo_plate)
    ids = location_id.(vec(children(wo_plate)))
    @test ids == collect(ids[1]:ids[1]+95)   # A1, B1, ... take consecutive ids

    rebuilt = reconstruct_children(location_id(wo_plate))
    @test wo_check(rebuilt) && location_id.(children(rebuilt)) == location_id.(children(wo_plate))

    full = reconstruct_location(location_id(wo_plate))
    @test wo_check(full)
    reconstruct_contents!(Well[w for w in vec(children(full))])
    @test quantity(stock(children(full)[2])) ≈ 10u"µL"
    @test quantity(stock(children(full)[1,2])) ≈ 20u"µL"

    reconstruct_children!(full)
    @test wo_check(full)

    released = release_location(full)
    @test wo_check(released)
    @test wo_check(commit_location!(released))
end

@testset "reconstruct_children! on one location or several" begin
    plate = reconstruct_location(location_id(wo_plate))
    room = reconstruct_location(location_id(wo_room))
    wells_before = location_id.(children(plate))
    held = Set(location_id.(children(room)))

    for target in ([plate,room], [plate], Location[room,plate[1,1]])
        @test isnothing(reconstruct_children!(target))
    end
    @test wo_check(plate) && location_id.(children(plate)) == wells_before
    @test Set(location_id.(children(room))) == held
    @test all(c -> CHESSCore.parent(c) === plate, children(plate))
    @test all(c -> CHESSCore.parent(c) === room, children(room))

    reconstruct_children!(room)
    @test all(c -> CHESSCore.parent(c) === room, children(room))
    @test isempty(children(plate[1,1]))
    @test isnothing(reconstruct_children!(Labware[]))
end
