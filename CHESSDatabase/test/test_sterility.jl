# Sterility (CHESS request 24): the flag is replayed from sterility observations and from the `aseptic` argument of
# transfers and discards. Every location is new (prefixed `st`).

st_well(name) = generate_location(Bottle1L,name)[1,1]
st_sterile(w,args...) = is_sterile(reconstruct_contents(location_id(w),args...))
st_raw(w) = reconstruct_contents(location_id(w)).sterile
st_drop_caches(w) = execute_db("DELETE FROM CachedContents WHERE LocationID = ?",(location_id(w),))

# the ledger-sequence table of the request: W the bottle, S the sterile water, P the powder, C a cylinder
st_W, st_S, st_P = st_well("st W"), st_well("st S"), st_well("st P")
st_C = st_well("st C")

@testset "sterility: the ledger-sequence table" begin
    observe(st_S,rgt"water",500u"mL"); observe(st_P,rgt"paba",50u"g")
    @test !st_sterile(st_W) && !st_sterile(st_S) && !st_sterile(st_P)

    observe(st_S,:sterile,true) # 1
    @test st_sterile(st_S)

    observe(st_W,:sterile,true) # 2
    @test st_sterile(st_W)

    upload(transfer!,st_S,st_W,100u"mL") # 3
    @test st_sterile(st_W) && st_sterile(st_S)

    upload(transfer!,st_P,st_W,5u"g";aseptic=false) # 4
    @test !st_sterile(st_W) && !st_sterile(st_P)

    observe(st_W,:sterile,true) # 5
    @test st_sterile(st_W)

    upload(transfer!,st_S,st_C,10u"mL";aseptic=false) # 6
    @test !st_sterile(st_S) && !st_sterile(st_C)
end

@testset "sterility: an aseptic transfer needs a sterile source, destination and transfer" begin
    a, b, c = st_well("st a"), st_well("st b"), st_well("st c")
    observe(a,rgt"water",200u"mL"); observe(a,:sterile,true); observe(b,:sterile,true)
    upload(transfer!,a,b,10u"mL")
    @test st_sterile(b) && st_sterile(a)
    upload(transfer!,a,c,10u"mL") # the destination is not sterile
    @test !st_sterile(c) && st_sterile(a)
    upload(discard!,a,10u"mL")
    @test st_sterile(a)
    upload(discard!,a,10u"mL";aseptic=false)
    @test !st_sterile(a)
end

@testset "sterility: a well holding an organism is not sterile whatever its flag" begin
    cult, w = st_well("st culture"), st_well("st sterile target")
    observe(cult,rgt"water",100u"mL"); observe(cult,org"SMU_UA159",1u"OD*mL")
    observe(cult,:sterile,true)
    @test st_raw(cult) && !st_sterile(cult)
    observe(w,:sterile,true)
    upload(transfer!,cult,w,1u"mL")
    @test !st_sterile(w)
end

@testset "sterility: observing a plate sets every well" begin
    plate = generate_location(WP96,"st plate")
    n = nrow(query_db("SELECT 1 FROM ObservedSterility"))
    observe(plate,:sterile,true)
    @test nrow(query_db("SELECT 1 FROM ObservedSterility")) - n == 96 # one row per well
    @test all(w->st_sterile(w),plate)
    observe(plate[1,1],:sterile,false)
    @test !st_sterile(plate[1,1]) && st_sterile(plate[1,2])
end

@testset "sterility: as of a sequence and time, and after the cache is dropped" begin
    w = st_well("st timeline")
    observe(w,rgt"water",50u"mL")
    seq_before = get_last_sequence_id()
    observe(w,:sterile,true)
    @test st_sterile(w)
    @test !st_sterile(w,seq_before)
    st_drop_caches(w)
    @test st_sterile(w)
    cache(w)
    upload(transfer!,w,st_well("st timeline dest"),1u"mL";aseptic=false)
    @test !st_sterile(w)
    execute_db("DELETE FROM CachedContents WHERE LocationID = ?",(location_id(w),))
    @test !st_sterile(w)
end

@testset "sterility: amending an entry with update" begin
    a, b = st_well("st amend a"), st_well("st amend b")
    observe(a,rgt"water",100u"mL"); observe(a,:sterile,true); observe(b,:sterile,true)
    l = upload(transfer!,a,b,10u"mL")
    @test st_sterile(a) && st_sterile(b)
    update(transfer!,a,b,10u"mL";replace=get_sequence_id(l),aseptic=false)
    @test !st_sterile(a) && !st_sterile(b)
    update(transfer!,a,b,10u"mL";replace=get_sequence_id(l))
    @test st_sterile(a) && st_sterile(b) # the amendment is aseptic again
end

@testset "sterility: observation_discrepancies reports a differing flag" begin
    w = st_well("st disc")
    observe(w,rgt"water",10u"mL")
    observe(w,:sterile,true)
    d = observation_discrepancies(location_id(w))
    row = only(eachrow(filter(r->r.Facet == "sterile",d)))
    @test row.Predicted == false && row.Observed == true
    observe(w,:sterile,true) # now the replay already says sterile
    @test nrow(filter(r->r.Facet == "sterile" && r.LedgerID != row.LedgerID,observation_discrepancies(location_id(w)))) == 0
end

@testset "sterility: encumbered transfers carry the flag" begin
    p = upload_protocol(upload_experiment("st enc","Ben"),"st enc")
    a, b = st_well("st enc a"), st_well("st enc b")
    observe(a,rgt"water",100u"mL"); observe(a,:sterile,true); observe(b,:sterile,true)
    encumber(p,transfer!,a,b,5u"mL";aseptic=false)
    @test nrow(query_db("SELECT 1 FROM EncumberedTransfers WHERE Aseptic = 0")) >= 1
    @test st_sterile(a) && st_sterile(b) # planned operations are not applied without encumbrances
    planned = reconstruct_contents(location_id(b);encumbrances=true)
    @test !is_sterile(planned)
end

@testset "sterility: a database made before the feature upgrades with every well non-sterile" begin
    mktempdir() do dir
        path = joinpath(dir,"old.db")
        create_db(path)
        db = SQLite.DB(path)
        for (t,c) in (("Transfers","Aseptic"),("Discards","Aseptic"),("EncumberedTransfers","Aseptic"),
                      ("CachedContents","IsSterile"),("EncumberedCachedContents","IsSterile"))
            DBInterface.execute(db,"ALTER TABLE $t DROP COLUMN $c")
        end
        DBInterface.execute(db,"DROP TABLE ObservedSterility")
        close(db)
        old = CHESSDatabase._current_db[]
        try
            connect_SQLite(path)
            @test CHESSDatabase._table_exists("ObservedSterility")
            for (t,c) in (("Transfers","Aseptic"),("Discards","Aseptic"),("CachedContents","IsSterile"))
                @test CHESSDatabase._column_exists(t,c)
            end
            w = generate_location(Bottle1L,"st old")[1,1]
            observe(w,rgt"water",10u"mL")
            @test !st_sterile(w)
        finally
            CHESSDatabase._current_db[] = old
        end
    end
end

@testset "sterility: reconstruct_location sets the sterile field, with and without a cache" begin
    w = st_well("st loc")
    observe(w,rgt"water",50u"mL"); observe(w,:sterile,true)
    for cached in (false,true)
        cached && cache(w)
        r = reconstruct_location(location_id(w))
        @test is_sterile(r) && r.sterile
        @test r.sterile == is_sterile(reconstruct_contents(location_id(w)))
    end
    upload(transfer!,w,st_well("st loc dest"),1u"mL";aseptic=false)
    r = reconstruct_location(location_id(w))
    @test !r.sterile && !is_sterile(r)
end
