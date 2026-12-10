# Planned reads: `encumber(protocol_id, plan_read!, loc, kind)` plans a read; the k-th real read of the kind on the
# location completes the k-th planned read. Every location here is new (prefixed `pr`).

pr_well(name) = generate_location(WP96,name)[1,1]
pr_protocol(name) = upload_protocol(upload_experiment(name,"Ben"),name)
pr_read(w,v) = upload(record_read!,w,Absorbance(v*u"percent",Dates.now()))
pr_status(p) = CHESSDatabase.get_encumbrance_status(p)

@testset "planned reads: recorded, named, not applied in memory" begin
    w = pr_well("pr plain")
    p = pr_protocol("pr plain")
    e = encumber(p,plan_read!,w,Absorbance)
    @test isempty(reads(w))
    row = CHESSDatabase.get_encumbered_read(e)
    @test nrow(row) == 1 && row.LocationID[1] == location_id(w) && row.ReadType[1] == "Absorbance" && row.Unit[1] == "percent"
    @test CHESSDatabase.get_encumbrance_operation(e) === CHESSDatabase.get_encumbered_read
    @test only(pr_status(p).Operation) == "Read"
    @test !only(pr_status(p).IsComplete)
    e_unit = encumber(p,plan_read!,w,Absorbance,u"mL")
    @test CHESSDatabase.get_encumbered_read(e_unit).Unit == ["mL"]
end

@testset "planned reads: the k-th real read of the kind on the location completes the k-th planned read" begin
    w, other = pr_well("pr series"), pr_well("pr other")
    p = pr_protocol("pr series")
    es = [encumber(p,plan_read!,w,Absorbance) for _ in 1:3]
    e_other = encumber(p,plan_read!,other,Absorbance)
    e_fluor = encumber(p,plan_read!,w,Fluorescence)
    @test CHESSDatabase.get_protocol_status([p]).Complete == [0]
    l1 = pr_read(w,1.0)
    pr_read(other,5.0) # another location: completes only e_other
    upload(record_read!,w,Fluorescence(2.0u"percent",Dates.now())) # another kind
    l2 = pr_read(w,2.0)
    st = pr_status(p)
    @test st.IsComplete == [true,true,false,true,true]
    @test st.LedgerID[1] == l1 && st.LedgerID[2] == l2 && ismissing(st.LedgerID[3])
    @test CHESSDatabase.get_protocol_status([p]).Complete == [4] && CHESSDatabase.get_protocol_status([p]).Total == [5]
    # the matches can be written, and are stable
    @test nrow(query_db("SELECT 1 FROM EncumbranceCompletion WHERE EncumbranceID IN (?,?,?)",(es...,))) == 0
    @test complete_planned_reads!(p) == 4
    @test complete_planned_reads!(p) == 0
    @test CHESSDatabase.get_protocol_status([p]).Complete == [4]
    l3 = pr_read(w,3.0)
    @test CHESSDatabase.get_encumbrance_completion([es[3]]).LedgerID == [l3]
    @test complete_planned_reads!(p) == 1
    @test CHESSDatabase.get_protocol_status([p]).Complete == [5]
end

@testset "planned reads: a read is matched once across protocols; status honours the time slice" begin
    w = pr_well("pr slices")
    p1, p2 = pr_protocol("pr slice 1"), pr_protocol("pr slice 2")
    e1 = encumber(p1,plan_read!,w,Absorbance)
    e2 = encumber(p2,plan_read!,w,Absorbance)
    seq0 = get_last_sequence_id()
    l1 = pr_read(w,1.0)
    complete_planned_reads!(p1)
    @test CHESSDatabase.get_encumbrance_completion([e1,e2]).IsComplete == [true,false]
    @test isempty(CHESSDatabase.planned_read_matches([e2]))
    l2 = pr_read(w,2.0)
    @test CHESSDatabase.planned_read_matches([e2]) == Dict(e2=>l2)
    @test isempty(CHESSDatabase.planned_read_matches([e2],seq0)) # before either read
end

@testset "planned reads: a voided real read no longer counts; voiding a completing read reopens the planned read" begin
    w = pr_well("pr void")
    p = pr_protocol("pr void")
    e1, e2 = encumber(p,plan_read!,w,Absorbance), encumber(p,plan_read!,w,Absorbance)
    l1 = pr_read(w,1.0)
    update(void!;replace=get_sequence_id(l1))
    @test isempty(CHESSDatabase.planned_read_matches([e1,e2])) # the only read is void
    @test complete_planned_reads!(p) == 0
    l2 = pr_read(w,2.0)
    @test CHESSDatabase.planned_read_matches([e1,e2]) == Dict(e1=>l2)
    @test complete_planned_reads!(p) == 1
    @test pr_status(p).IsComplete == [true,false]
    update(void!;replace=get_sequence_id(l2)) # voided after completing: the planned read is open again
    st = pr_status(p)
    @test st.IsComplete == [false,false]
    @test CHESSDatabase.get_protocol_status([p]).Complete == [0]
    l3 = pr_read(w,3.0) # the next real read completes it
    @test CHESSDatabase.planned_read_matches([e1,e2]) == Dict(e1=>l3)
    @test complete_planned_reads!(p) == 1
    st = pr_status(p)
    @test st.IsComplete == [true,false] && st.LedgerID[1] == l3
    @test CHESSDatabase.get_protocol_status([p]).Complete == [1]
end

@testset "planned reads: the table is created for a database that lacks it" begin
    execute_db("DROP TABLE EncumberedReads")
    @test "EncumberedReads" in CHESSDatabase._missing_schema_pieces()
    CHESSDatabase._ensure_encumbered_read_table!()
    @test !("EncumberedReads" in CHESSDatabase._missing_schema_pieces())
    @test nrow(query_db("SELECT 1 FROM EncumberedReads")) == 0
    CHESSDatabase.create_indexes!()
end
