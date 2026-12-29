# A read can name the strain it measures (a viability result), so a culture holding several strains keeps their
# results apart. `latest_read` gives the latest read of a kind at a time with its age.
const TrypanBlueViability = add_read_kind!(:TrypanBlueViability; unit=u"percent")
const LiveDeadViability = add_read_kind!(:LiveDeadViability; unit=u"percent")
const ColonyCount = add_read_kind!(:ColonyCount; unit=u"mL^-1")

@testset "reads that name a strain" begin
    w = generate_location(WP96,"vr culture")[1,1]
    t0 = Dates.DateTime(2026,3,1,12)
    r_a = TrypanBlueViability(92.0u"percent",t0;strain="vr_strain_a")
    @test read_strain(r_a) == "vr_strain_a" && isnothing(read_strain(TrypanBlueViability(92.0u"percent",t0)))
    @test r_a != TrypanBlueViability(92.0u"percent",t0) && hash(r_a) != hash(TrypanBlueViability(92.0u"percent",t0))
    @test_throws ArgumentError TrypanBlueViability(92.0u"percent",t0;strain=" ")
    @test dict_to_read(read_to_dict(r_a)) == r_a

    upload(record_read!,w,r_a)
    upload(record_read!,w,TrypanBlueViability(80.0u"percent",t0+Dates.Hour(2);strain="vr_strain_b"))
    upload(record_read!,w,TrypanBlueViability(88.0u"percent",t0+Dates.Hour(4);strain="vr_strain_a"))
    upload(record_read!,w,ColonyCount(2.0e6u"mL^-1",t0+Dates.Hour(5)))
    @test nrow(query_db("SELECT * FROM Strains WHERE Name IN ('vr_strain_a','vr_strain_b')")) == 2
    @test nrow(query_db("SELECT 1 FROM Reads WHERE LocationID = ? AND StrainComponentID IS NULL",(location_id(w),))) == 1

    # the reads come back with their strain
    loc = CHESSDatabase.reconstruct_reads(location_id(w))
    @test sort([something(read_strain(r),"") for r in reads(loc)]) == ["","vr_strain_a","vr_strain_a","vr_strain_b"]

    id = location_id(w)
    tnow = t0+Dates.Hour(6)
    a = latest_read(id,TrypanBlueViability,tnow;strain="vr_strain_a")
    @test quantity(a.read) == 88.0u"percent" && a.age == Dates.Hour(2)
    @test quantity(latest_read(id,:TrypanBlueViability,t0+Dates.Hour(3);strain=Strain("vr_strain_a")).read) == 92.0u"percent" # the time bounds the search
    @test quantity(latest_read(id,"TrypanBlueViability",tnow;strain="vr_strain_b").read) == 80.0u"percent"
    @test quantity(latest_read(id,TrypanBlueViability,tnow).read) == 88.0u"percent" # no strain given: any read of the kind
    @test isnothing(latest_read(id,TrypanBlueViability,t0-Dates.Hour(1);strain="vr_strain_a")) # none yet
    @test isnothing(latest_read(id,LiveDeadViability,tnow)) # no read of that kind
    @test isnothing(latest_read(id,TrypanBlueViability,tnow;strain="vr_never_recorded"))
    @test latest_read(id,ColonyCount,tnow).age == Dates.Hour(1)
end

@testset "the read strain column exists and the upgrade is a no-op on a current database" begin
    @test CHESSDatabase._column_exists("Reads","StrainComponentID")
    @test isnothing(CHESSDatabase._ensure_read_strain_column!())
end
