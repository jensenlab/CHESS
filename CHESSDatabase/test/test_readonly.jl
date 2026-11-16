# connect_SQLite(path; readonly=true): opens the file read-only and writes nothing, not even the schema upgrades.

@testset "readonly: reconstruct from a copy, the bytes stay the same and a write fails" begin
    with_scratch_db() do path
        w = generate_location(Bottle1L,"ro well")[1,1]
        observe(w,rgt"water",50u"mL"); observe(w,:sterile,true)
        id = location_id(w)
        copy_path = tempname()*".db"
        cp(path,copy_path)
        try
            before = read(copy_path)
            @test_logs connect_SQLite(copy_path;readonly=true) # a complete schema: silent
            @test SQLite.C.sqlite3_db_readonly(CHESSDatabase._current_db[].handle,"main") == 1
            r = reconstruct_location(id)
            @test is_sterile(reconstruct_contents(id))
            @test quantity(CHESSCore.stock(r)) == 50u"mL"
            @test_throws SQLite.SQLiteException execute_db("INSERT INTO Ledger(Time) VALUES (1)")
            @test_throws SQLite.SQLiteException execute_db("DELETE FROM Ledger")
            @test_throws SQLite.SQLiteException observe(w,rgt"water",1u"mL") |> upload
            @test read(copy_path) == before
            @test !isfile(copy_path*"-journal")
        finally
            connect_SQLite(path)
            rm(copy_path;force=true)
        end
    end
end

@testset "readonly: an old schema is not upgraded, with one warning" begin
    with_scratch_db() do path
        copy_path = tempname()*".db"
        cp(path,copy_path)
        db = SQLite.DB(copy_path)
        DBInterface.execute(db,"DROP TABLE Discards")
        DBInterface.execute(db,"DROP TABLE ObservedSterility")
        close(db)
        try
            before = read(copy_path)
            @test_logs (:warn,r"read-only.*Discards.*ObservedSterility") connect_SQLite(copy_path;readonly=true)
            @test !CHESSDatabase._table_exists("Discards")
            @test read(copy_path) == before
            connect_SQLite(copy_path) # a normal connection still upgrades it
            @test CHESSDatabase._table_exists("Discards") && CHESSDatabase._table_exists("ObservedSterility")
        finally
            connect_SQLite(path)
            rm(copy_path;force=true)
        end
    end
end

@testset "readonly: a file that does not exist is an error and is not created" begin
    p = tempname()*".db"
    @test_throws ArgumentError connect_SQLite(p;readonly=true)
    @test !isfile(p)
end
