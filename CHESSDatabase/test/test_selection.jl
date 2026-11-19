# Component selection: transfers and discards that take one class of component (Liquid, Solid, Organism, Solution).
# Every location is new (prefixed `sx`). Ground truth is an in-memory model built with CHESSCore operations.

import CHESSDatabase: get_transfer_ancestors, _get_transfer_ancestors_global, LOCAL_KEY_LIMIT, BULK_FRACTION, _row_class,
    reconstruction_mode, _check_draw
sx_org = org"SMU_UA159"

sx_stock(w;kw...) = stock(reconstruct_contents(location_id(w);kw...))
sx_same(a,b) = (a isa Empty && b isa Empty) || (!(a isa Empty) && !(b isa Empty) && isapprox(a,b;rtol=1e-9))

# a well holding 100 mL of water, 10 g of paba and 2 OD mL of cells, in the database and in a model
function sx_culture(name)
    w = generate_location(Bottle1L,name)[1,1]
    observe(w,rgt"water",100u"mL"); observe(w,rgt"paba",10u"g"); observe(w,sx_org,2u"OD*mL")
    m = Well(nothing,name,Well1000000;stock=(2u"OD*mL"*sx_org)+(10u"g"*rgt"paba")+(100u"mL"*rgt"water"))
    return w,m
end
sx_model(name) = Well(nothing,name,Well1000000)

sx_src,sx_msrc = sx_culture("sx src")
sx_a = generate_location(Bottle1L,"sx a")[1,1]; sx_ma = sx_model("sx a")
sx_b = generate_location(Bottle1L,"sx b")[1,1]; sx_mb = sx_model("sx b")
sx_c = generate_location(Bottle1L,"sx c")[1,1]; sx_mc = sx_model("sx c")

# one ledger of selective and proportional operations through a chain
sx_ops = [
    (transfer!,sx_src,sx_a,20u"mL",(class=Liquid,)),
    (transfer!,sx_src,sx_b,1u"OD*mL",(class=Organism,)),
    (discard!,sx_src,4u"g",(class=Solid,)),
    (transfer!,sx_a,sx_c,5u"mL",(class=Solution,)),
    (discard!,sx_src,10u"mL",(class=Liquid,)),
    (transfer!,sx_src,sx_b,10u"mL",()),
]
sx_models = Dict(sx_src=>sx_msrc,sx_a=>sx_ma,sx_b=>sx_mb,sx_c=>sx_mc)
for (fun,args...,kw) in sx_ops
    mod_args = map(a -> a isa Well ? sx_models[a] : a,args)
    fun(mod_args...;kw...)
    upload(fun,args...;kw...)
end
sx_wells = [(sx_src,sx_msrc),(sx_a,sx_ma),(sx_b,sx_mb),(sx_c,sx_mc)]

@testset "selection: the class is recorded with the operation" begin
    @test CHESSDatabase._column_exists("Transfers","ComponentClass") && CHESSDatabase._column_exists("Discards","ComponentClass")
    @test CHESSDatabase._column_exists("EncumberedTransfers","ComponentClass") && CHESSDatabase._table_exists("EncumberedDiscards")
    t = query_db("SELECT ComponentClass FROM Transfers WHERE Source = ? ORDER BY ID",(location_id(sx_src),)).ComponentClass
    @test isequal(collect(t),["liquid","organism",missing])
    d = query_db("SELECT ComponentClass FROM Discards WHERE Source = ? ORDER BY ID",(location_id(sx_src),)).ComponentClass
    @test isequal(collect(d),["solid","liquid"])
    @test_throws ArgumentError upload(transfer!,sx_a,sx_c,1u"mL";class=Gas)
end

@testset "selection: replay equals the in-memory model on every path" begin
    for (w,m) in sx_wells
        @test sx_same(sx_stock(w),stock(m))
    end
    # without caches, with the bulk closure, with the global queries
    execute_db("DELETE FROM CachedContents")
    for (w,m) in sx_wells
        @test sx_same(sx_stock(w),stock(m))
    end
    old = (LOCAL_KEY_LIMIT[],BULK_FRACTION[])
    try
        LOCAL_KEY_LIMIT[] = 0; BULK_FRACTION[] = -1.0
        execute_db("DELETE FROM CachedContents")
        for (w,m) in sx_wells
            @test sx_same(sx_stock(w),stock(m))
        end
    finally
        LOCAL_KEY_LIMIT[],BULK_FRACTION[] = old
    end
    old_mode = reconstruction_mode[]
    try
        reconstruction_mode[] = :legacy
        execute_db("DELETE FROM CachedContents")
        for (w,m) in sx_wells
            @test sx_same(sx_stock(w),stock(m))
        end
    finally
        reconstruction_mode[] = old_mode
    end
    @test sx_same(stock(reconstruct_location(location_id(sx_a))),stock(sx_ma))
    # the cache a replay wrote is right
    @test sx_same(sx_stock(sx_src),stock(sx_msrc))
    @test organisms(stock(sx_mb))[sx_org] ≈ (1+1/7)*u"OD*mL" && liquids(stock(sx_ma))[rgt"water"] ≈ 15u"mL"
end

@testset "selection: every closure query returns the ComponentClass column" begin
    ids = [location_id(sx_c)]
    for enc in (false,true)
        @test "ComponentClass" in names(_get_transfer_ancestors_global(ids,0,get_last_sequence_id(),Dates.now();encumbrances=enc))
    end
    @test "ComponentClass" in names(get_transfer_ancestors(ids))
    for (limit,fraction) in ((0,-1.0),(10^6,2.0))
        old = (LOCAL_KEY_LIMIT[],BULK_FRACTION[])
        try
            LOCAL_KEY_LIMIT[] = limit; BULK_FRACTION[] = fraction
            rows = get_transfer_ancestors(ids)
            @test "ComponentClass" in names(rows)
            @test any(!ismissing,rows.ComponentClass)
        finally
            LOCAL_KEY_LIMIT[],BULK_FRACTION[] = old
        end
    end
    @test_throws ErrorException _row_class((Source=1,))
    @test _row_class((ComponentClass=missing,)) === nothing
    @test _row_class((ComponentClass="solution",)) === Solution
    @test_throws ErrorException _row_class((ComponentClass="gas",))
end

@testset "selection: refused operations write nothing" begin
    n = nrow(query_db("SELECT 1 FROM Transfers")) + nrow(query_db("SELECT 1 FROM Discards"))
    @test_throws Exception upload(discard!,sx_b,1u"g";class=Solid)        # holds no solid
    @test_throws Exception upload(discard!,sx_src,500u"mL";class=Liquid)  # more than it holds
    @test_throws Exception upload(discard!,sx_src,1u"g";class=Liquid)     # wrong dimension
    @test nrow(query_db("SELECT 1 FROM Transfers")) + nrow(query_db("SELECT 1 FROM Discards")) == n
end

@testset "selection: an unfilled selective draw is reported with its class" begin
    w = generate_location(Bottle1L,"sx unfilled")[1,1]
    observe(w,rgt"water",10u"mL")
    l = append_ledger()
    execute_db("INSERT INTO Discards(LedgerID,Source,Quantity,Unit,Time,ComponentClass) VALUES(?,?,?,?,?,?)",(l,location_id(w),1.0,"g",CHESSDatabase.db_time(Dates.now()),"solid"))
    err = try; reconstruct_contents(location_id(w)); nothing; catch e; e; end
    @test err isa UnfilledDrawError && err.class === Solid
    @test occursin("solid",sprint(showerror,err))
    @test CHESSDatabase.shortfall(err) ≈ 1u"g"
    execute_db("UPDATE Discards SET ComponentClass = 'plasma' WHERE LedgerID = ?",(l,))
    execute_db("DELETE FROM CachedContents WHERE LocationID = ?",(location_id(w),))
    @test_throws Exception reconstruct_contents(location_id(w))
    execute_db("DELETE FROM Discards WHERE LedgerID = ?",(l,)) # leave the shared ledger replayable
end

@testset "selection: amending a selective operation" begin
    w,m = sx_culture("sx amend")
    l1 = upload(discard!,w,10u"mL";class=Liquid); discard!(m,10u"mL";class=Liquid)
    @test sx_same(sx_stock(w),stock(m))
    update(discard!,w,30u"mL";class=Liquid,replace=get_sequence_id(l1))
    m2 = Well(nothing,"sx amend m2",Well1000000;stock=(2u"OD*mL"*sx_org)+(10u"g"*rgt"paba")+(100u"mL"*rgt"water")); discard!(m2,30u"mL";class=Liquid)
    @test sx_same(sx_stock(w),stock(m2))
    @test_throws Exception update(discard!,w,200u"mL";class=Liquid,replace=get_sequence_id(l1))
    @test sx_same(sx_stock(w),stock(m2))
end

@testset "selection: planned transfers and discards" begin
    w,m = sx_culture("sx plan src")
    d = generate_location(Bottle1L,"sx plan dest")[1,1]; md = sx_model("sx plan dest")
    exp_id = upload_experiment("sx plan","Ben"); p = upload_protocol(exp_id,"sx plan")
    e1 = encumber(p,transfer!,w,d,25u"mL";class=Liquid); transfer!(m,md,25u"mL";class=Liquid)
    e2 = encumber(p,discard!,w,3u"g";class=Solid); discard!(m,3u"g";class=Solid)
    e3 = encumber(p,discard!,w,10u"mL")
    discard!(m,10u"mL")
    enforce_t = Dates.now()
    @test sx_same(stock(reconstruct_contents(location_id(w);encumbrances=true)),stock(m))
    @test sx_same(stock(reconstruct_contents(location_id(d);encumbrances=true)),stock(md))
    @test sx_same(sx_stock(w),stock(sx_culture("sx plan check")[2])) # nothing planned is seen without encumbrances
    classes = query_db("SELECT ComponentClass FROM EncumberedTransfers WHERE EncumbranceID = ?",(e1,)).ComponentClass
    @test isequal(collect(classes),["liquid"])
    @test isequal(collect(query_db("SELECT ComponentClass FROM EncumberedDiscards ORDER BY ID").ComponentClass[end-1:end]),["solid",missing])
    status = CHESSDatabase.get_encumbrance_status(p)
    @test sort(collect(status.Operation)) == ["Discard","Discard","Transfer"]
    @test CHESSDatabase.isa_encumbered_discard(e2) && !CHESSDatabase.isa_encumbered_discard(e1)
    # the planned history sees a protocol that only discards
    @test CHESSDatabase._planned_contents_touch(location_id(w),get_last_sequence_id(),Dates.now())
    # a planned draw of a class the well does not hold
    p2 = upload_protocol(exp_id,"sx plan 2")
    empty_w = generate_location(Bottle1L,"sx plan empty")[1,1]
    observe(empty_w,rgt"water",5u"mL")
    e4 = encumber(p2,discard!,empty_w,1u"mL")
    execute_db("INSERT INTO EncumberedDiscards(EncumbranceID,Source,Quantity,Unit,ComponentClass) VALUES(?,?,?,?,?)",(upload_encumbrance(p2),location_id(empty_w),1.0,"g","solid"))
    err = try; reconstruct_contents(location_id(empty_w);encumbrances=true); nothing; catch e; e; end
    @test err isa UnfilledDrawError && err.class === Solid && err.encumbrance_id > 0
end

@testset "selection: a selective transfer through a trace" begin
    w = generate_location(Bottle1L,"sx trace src")[1,1]
    observe(w,rgt"water",100u"mL"); observe(w,sx_org,2u"OD*mL")
    observe(w.parent,Lot("SX Supplier","SX-1","SX-LOT"))
    d = generate_location(Bottle1L,"sx trace dest")[1,1]
    upload(transfer!,w,d,1u"OD*mL";class=Organism)
    tr = trace_contents(location_id(d))
    @test nrow(tr) == 1 && tr.Component[1] == sx_org && tr.Lot[1].lot == "SX-LOT" && tr.Quantity[1] ≈ 1u"OD*mL"
    src_tr = trace_contents(location_id(w))
    q = Dict(r.Component=>r.Quantity for r in eachrow(src_tr))
    @test q[sx_org] ≈ 1u"OD*mL" && q[rgt"water"] ≈ 100u"mL"
    upload(discard!,w,40u"mL";class=Liquid)
    q = Dict(r.Component=>r.Quantity for r in eachrow(trace_contents(location_id(w))))
    @test q[rgt"water"] ≈ 60u"mL" && q[sx_org] ≈ 1u"OD*mL"
end

@testset "selection: a database made before the feature upgrades with NULL classes" begin
    mktempdir() do dir
        path = joinpath(dir,"old.db")
        create_db(path)
        db = SQLite.DB(path)
        for t in ("Transfers","Discards","EncumberedTransfers")
            DBInterface.execute(db,"ALTER TABLE $t DROP COLUMN ComponentClass")
        end
        DBInterface.execute(db,"DROP TABLE EncumberedDiscards")
        close(db)
        old = CHESSDatabase._current_db[]
        try
            @test_logs (:warn,r"EncumberedDiscards") match_mode=:any connect_SQLite(path;readonly=true)
            connect_SQLite(path)
            @test CHESSDatabase._table_exists("EncumberedDiscards")
            for t in ("Transfers","Discards","EncumberedTransfers")
                @test CHESSDatabase._column_exists(t,"ComponentClass")
            end
            a = generate_location(Bottle1L,"sx old a")[1,1]; b = generate_location(Bottle1L,"sx old b")[1,1]
            observe(a,rgt"water",10u"mL")
            upload(transfer!,a,b,4u"mL")
            @test isequal(collect(query_db("SELECT ComponentClass FROM Transfers").ComponentClass),[missing])
            @test liquids(sx_stock(b))[rgt"water"] ≈ 4u"mL"
            upload(discard!,a,1u"mL";class=Liquid)
            @test liquids(sx_stock(a))[rgt"water"] ≈ 5u"mL"
        finally
            CHESSDatabase._current_db[] = old
        end
    end
end
