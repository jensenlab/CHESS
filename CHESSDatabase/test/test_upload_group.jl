# upload_group: several operations that commit or roll back together. Every location is new (prefixed `ug`).

ug_water(w) = liquids(stock(reconstruct_contents(location_id(w))))[rgt"water"]
ug_counts() = (nrow(query_db("SELECT 1 FROM Ledger")),nrow(query_db("SELECT 1 FROM Discards")),nrow(query_db("SELECT 1 FROM Transfers")))

ug_src = commit_location!(build_location(Bottle1L,"ug src"))
ug_dest = generate_location(Bottle1L,"ug dest")[1,1]
observe(ug_src[1,1],rgt"water",500u"mL")

@testset "upload_group: nested savepoints roll back inner and outer work" begin
    # the property upload_group relies on: sql_transaction inside sql_transaction is a savepoint
    execute_db("CREATE TABLE IF NOT EXISTS UgProbe(x INTEGER)")
    n() = nrow(query_db("SELECT 1 FROM UgProbe"))
    sql_transaction() do
        execute_db("INSERT INTO UgProbe VALUES(1)")
        try sql_transaction(()->(execute_db("INSERT INTO UgProbe VALUES(2)");error("inner"))) catch end
    end
    @test n() == 1
    try sql_transaction() do
        sql_transaction(()->execute_db("INSERT INTO UgProbe VALUES(3)"))
        error("outer")
    end catch end
    @test n() == 1
    execute_db("DROP TABLE UgProbe")
end

@testset "upload_group: a successful group commits every step" begin
    ids = upload_group() do
        a = upload(discard!,ug_src[1,1],100u"mL")
        b = upload(transfer!,ug_src[1,1],ug_dest,50u"mL")
        (a,b)
    end
    @test ids[2] == ids[1]+1
    @test ug_water(ug_src[1,1]) ≈ 350u"mL"
    @test ug_water(ug_dest) ≈ 50u"mL"
    @test liquids(stock(ug_src[1,1]))[rgt"water"] ≈ 350u"mL"
end

@testset "upload_group: a failing second step undoes the first" begin
    before = ug_counts()
    @test_throws Exception upload_group() do
        upload(discard!,ug_src[1,1],100u"mL")
        upload(transfer!,ug_src[1,1],ug_dest,5u"L") # more than the well holds
    end
    @test ug_counts() == before
    @test ug_water(ug_src[1,1]) ≈ 350u"mL"
    # the in-memory locations are what the database says, not what the first step left behind
    @test liquids(stock(ug_src[1,1]))[rgt"water"] ≈ 350u"mL"
    @test liquids(stock(ug_dest))[rgt"water"] ≈ 50u"mL"
    fresh = reconstruct_location(location_id(ug_src[1,1]))
    @test stock(fresh) == stock(ug_src[1,1])
    # and the ledger is still usable
    upload(discard!,ug_src[1,1],50u"mL")
    @test ug_water(ug_src[1,1]) ≈ 300u"mL"
end

@testset "upload_group: groups nest" begin
    before = ug_counts()
    # an inner group that fails and is caught rolls back only itself
    upload_group() do
        upload(discard!,ug_src[1,1],10u"mL")
        try
            upload_group() do
                upload(discard!,ug_src[1,1],20u"mL")
                error("inner")
            end
        catch
        end
    end
    @test ug_water(ug_src[1,1]) ≈ 290u"mL"
    @test liquids(stock(ug_src[1,1]))[rgt"water"] ≈ 290u"mL"
    # an inner group that succeeds is undone with the outer one
    before = ug_counts()
    @test_throws ErrorException upload_group() do
        upload_group() do
            upload(discard!,ug_src[1,1],10u"mL")
        end
        error("outer")
    end
    @test ug_counts() == before
    @test ug_water(ug_src[1,1]) ≈ 290u"mL"
    @test liquids(stock(ug_src[1,1]))[rgt"water"] ≈ 290u"mL"
end

@testset "upload_group: update inside a group, and no state left behind" begin
    @test isempty(CHESSDatabase._group_touched)
    seq = get_last_sequence_id()
    @test_throws Exception upload_group() do
        update(discard!,ug_src[1,1],5u"mL")
        error("after update")
    end
    @test get_last_sequence_id() == seq
    @test ug_water(ug_src[1,1]) ≈ 290u"mL"
    @test isempty(CHESSDatabase._group_touched)
end
