using CHESSCore, CHESSDatabase, Test, Unitful, UUIDs, SQLite, DataFrames, Dates
import CHESSExperiments # kept qualified -- CHESSDatabase already exports its own unrelated `Run`

@testset "db_utils: not-connected error stubs" begin
    # the only point in this process where connect_SQLite hasn't run yet -- once it does (via
    # build_test_database.jl below), _current_db[] is set and these calls succeed instead.
    @test_throws ErrorException CHESSDatabase.execute_db("SELECT 1")
    @test_throws ErrorException CHESSDatabase.query_db("SELECT 1")
    @test_throws ErrorException CHESSDatabase.execute_db("SELECT 1",())
    @test_throws ErrorException CHESSDatabase.query_db("SELECT 1",())
    @test_throws ErrorException CHESSDatabase.sql_transaction(()->nothing)
    @test_throws ErrorException CHESSDatabase.sql_commit("x")
    @test_throws ErrorException CHESSDatabase.sql_rollback("x")
end

println("building sample database...")

include("build_test_database.jl")
include("test_helpers.jl")

println("sample database complete.")

println("testing cache repair tools...")

include("test_cache_repair.jl")
println("cache repair complete")

include("test_reconstruct_contents_bootstrap.jl")

include("test_reconstruct_encumbrances.jl")

include("test_encumbrance_bootstrap.jl")

include("test_encumbered_observation.jl")

include("test_migrate_chemistry.jl")

include("test_definitions.jl")
include("test_dna.jl")

include("test_reconstruct_contents_ancestor_closure.jl")

include("test_phase0_fixes.jl")

include("test_ledger_indexes.jl")
include("test_reagent_type_string.jl")
include("test_lot_expiry_untraced.jl")
include("test_placements.jl")

# Fixtures used by testsets below that originally relied on core_runtests.jl's script-level bindings
# (b = a Mixture stock; Cl⁻ = a test-local dissociation Species) -- now that CHESSCore and
# CHESSDatabase are separate packages with independent test processes, these need their own copy here.
b=10u"g"*rgt"paba" # mixture
const Cl⁻=CHESSCore.Species("Cl-",-1,"Cl")

@testset "upload() rejects uncommitted locations without a phantom ledger row" begin
    # upload's `ledger_id` default (append_ledger()) used to be evaluated before the commit check,
    # so append_ledger()'s ledger write already happened by the time UncommittedLocationError fired --
    # confirm no ledger row is left behind now that the check runs first.
    before = get_last_sequence_id()
    @test_throws UncommittedLocationError upload(set_attribute!,build_location("eph upload test"),Temperature(1u"°C"))
    @test get_last_sequence_id() == before
    # cache()'s commit check runs before its DB-touching default argument is resolved, so this
    # throws UncommittedLocationError -- not a raw "use connect_SQLite" error.
    @test_throws UncommittedLocationError cache(build_location(WP96,"eph cache test"))
end

@testset "commit_location! / release_location" begin
    eph_root = build_location("merge test room")
    eph_plate = build_location(WP96,"merge test plate")
    move_into!(eph_root,eph_plate)
    set_attribute!(eph_root,Temperature(19u"°C"))
    lock!(eph_plate)
    deposit!(eph_plate[1,1],0.1u"g"*rgt"paba")

    committed = commit_location!(eph_root)
    @test CHESSCore.is_committed(committed)
    @test !CHESSCore.is_committed(eph_root) # the original uncommitted tree is left untouched
    @test environment(committed)[:Temperature] == Temperature(19u"°C")

    committed_plate = children(committed)[1]
    @test is_locked(committed_plate)
    @test stock(committed_plate[1,1]) == stock(eph_plate[1,1])

    # reconstruct_children! deliberately builds shallow child references (see its docstring), so
    # compare root-level identity/environment rather than a full recursive softequal against the
    # committed tree's deeply-populated children
    preview = reconstruct_location(location_id(committed))
    @test location_id(preview) == location_id(committed)
    @test preview isa CHESSCore.GenericLocation && committed isa CHESSCore.GenericLocation
    @test environment(preview)[:Temperature] == environment(committed)[:Temperature]
    @test location_id(children(preview)[1]) == location_id(committed_plate)

    # release_location is the inverse: strips real IDs back out, no database calls
    released = release_location(committed)
    @test !CHESSCore.is_committed(released)
    @test CHESSCore.softequal(released,eph_root)

    # merge scenario: two independently-built uncommitted pieces, combined under a fresh root, then
    # committed together into the (same, for this test) database with fresh non-colliding IDs
    piece1 = release_location(commit_location!(build_location(WP96,"merge piece 1")))
    piece2 = release_location(commit_location!(build_location(WP96,"merge piece 2")))
    merged_root = build_location("merged room")
    move_into!(merged_root,piece1)
    move_into!(merged_root,piece2)
    committed_merge = commit_location!(merged_root)
    committed_children_ids = location_id.(children(committed_merge))
    @test length(unique(committed_children_ids)) == 2
    @test all(!isnothing,committed_children_ids)
end

@testset "Non-mutating variants removed; reconstruct_location previews correctly" begin
    # `toggle_lock`/`activate`/`deactivate`/`toggle_activity`/`sterilize`/`drain`/`transfer` don't
    # collide with any Base name, so a plain isdefined check is unambiguous for them.
    @test !isdefined(CHESSCore,:toggle_lock)
    @test !isdefined(CHESSCore,:activate) && !isdefined(CHESSCore,:deactivate) && !isdefined(CHESSCore,:toggle_activity)
    @test !isdefined(CHESSCore,:sterilize) && !isdefined(CHESSCore,:drain) && !isdefined(CHESSCore,:transfer)
    @test !isdefined(CHESSCore,:move_into)
    @test !isdefined(CHESSCore,:set_attribute)
    # `lock`/`unlock`/`empty` collide with real Base names (threading locks, collections), so check the
    # specific removed method instead of the bare name.
    @test !hasmethod(Base.lock,Tuple{CHESSCore.Location})
    @test !hasmethod(Base.unlock,Tuple{CHESSCore.Location})
    @test !hasmethod(Base.empty,Tuple{CHESSCore.Well})
    # the ! forms must still exist
    @test isdefined(CHESSCore,:lock!) && isdefined(CHESSCore,:sterilize!) && isdefined(CHESSCore,:drain!) && isdefined(CHESSCore,:transfer!)

    # documented preview pattern: reconstruct_location gives an independent copy; mutating it never
    # touches the real, live object
    real_well = children(plate1)[1,1]
    preview = reconstruct_location(location_id(real_well))
    original_stock = stock(real_well)
    drain!(preview)
    @test stock(real_well) == original_stock # untouched by mutating the reconstructed copy
end

@testset "DataFrame interop" begin
    # component_to_string / string_to_component round-trip a registered reagent by symbol, not name
    @test component_to_string(rgt"water";reagent_context=[CHESSCore,TestChemOrg]) == "water"
    @test string_to_component("water",u"percent";reagent_context=[CHESSCore,TestChemOrg]) == rgt"water"

    # concentration(::Stock,::Solid) is now relative to quantity(stock) (a mass for Mixture), via
    # _relative_amount -- same-dimension (mass/mass here) means percent, not a density-style ratio
    conc = concentration(b,rgt"paba") # b = 10u"g"*rgt"paba", a pure-paba Mixture
    @test conc ≈ 100u"percent"

    # labware_to_df / df_to_labware round-trip, "q" format
    bottle = generate_location(Bottle1L,"df interop test bottle")
    deposit!(bottle.children[1],10u"g"*rgt"paba")
    df_q,units_q = labware_to_df(bottle,"q";reagent_context=[CHESSCore,TestChemOrg])
    @test df_q.labware[1] == string(product(bottle).name) # product-based, not typeof(lw)
    lws_q = df_to_labware(df_q,units_q;reagent_context=[CHESSCore,TestChemOrg])
    @test product(lws_q[1]) == product(bottle)
    @test stock(lws_q[1][df_q.well[1]]) == stock(bottle.children[1])

    # "vc" format round-trip on a Solution-derived stock (fits vc's volume/concentration model)
    bottle2 = generate_location(Bottle1L,"df interop test bottle vc")
    deposit!(bottle2.children[1],100u"mL"*rgt"water")
    df_vc,units_vc = labware_to_df(bottle2,"vc";reagent_context=[CHESSCore,TestChemOrg])
    lws_vc = df_to_labware(df_vc,units_vc;reagent_context=[CHESSCore,TestChemOrg])
    @test stock(lws_vc[1][df_vc.well[1]]) == stock(bottle2.children[1])

    # "vc" format now also works on a Mixture-derived stock -- previously crashed (MethodError) since
    # the exported concentration unit was always g/µL regardless of the total's dimension
    bottle3 = generate_location(Bottle1L,"df interop test bottle vc mixture")
    deposit!(bottle3.children[1],10u"g"*rgt"paba")
    df_vc3,units_vc3 = labware_to_df(bottle3,"vc";reagent_context=[CHESSCore,TestChemOrg])
    @test units_vc3[1,"paba"] == "%"
    lws_vc3 = df_to_labware(df_vc3,units_vc3;reagent_context=[CHESSCore,TestChemOrg])
    @test stock(lws_vc3[1][df_vc3.well[1]]) == stock(bottle3.children[1])

    # volume_estimate(::Mixture): a solid with unknown density no longer poisons the whole estimate
    # to 0 -- it's excluded, and a warning is emitted, but known-density solids still contribute
    mix = 10u"g"*rgt"paba" + 5u"g"*rgt"iron_nitrate" # paba has known density, iron_nitrate doesn't
    @test_logs (:warn,r"density unknown") volume_estimate(mix)
    vol = volume_estimate(mix)
    @test vol > 0u"mL"
    @test vol ≈ uconvert(u"mL",10u"g"/density(rgt"paba"))

    # vc_to_stock gives a clear error (not a deep MethodError) for a dimensionally-mismatched
    # hand-authored concentration unit (a density-style unit against a mass-typed total)
    vc_bad = DataFrame(volume=[10.0],paba=[1.0])
    units_bad = DataFrame(volume=["g"],paba=["g/µL"])
    @test_throws ErrorException vc_to_stock(vc_bad,units_bad;reagent_context=[CHESSCore,TestChemOrg])
end

@testset "Separate Species/Reagent DB registries" begin
    # bug fix: Reagents is keyed by ComponentID now, not Name -- a Solid and a Liquid sharing a name
    # (distinct Reagent values per value-based equality) each get their own persisted row
    s1 = Solid("dbtest",137.14u"g/mol",1.35u"g/mL")
    l1 = Liquid("dbtest",200.0u"g/mol",0.9u"g/mL")
    id_s1 = CHESSDatabase.upload_component(s1)
    id_l1 = CHESSDatabase.upload_component(l1)
    rows = query_db("SELECT * FROM Reagents WHERE Name='dbtest' ORDER BY ComponentID")
    @test nrow(rows) == 2
    @test rows[1,:MolecularWeight] == 137.14 && rows[1,:Density] == 1.35
    @test rows[2,:MolecularWeight] == 200.0 && rows[2,:Density] == 0.9

    # dissolution round-trips through the Species/Dissolutions tables
    hcl_db = Solid("hcl_dbtest",36.46u"g/mol",1.0u"g/mL")
    set_dissolution!(hcl_db,Dissolution(Dict(H⁺=>1,Cl⁻=>1)))
    id_hcl = CHESSDatabase.upload_component(hcl_db)
    comp_rows = query_db("""
        SELECT c.Name, c.Charge, c.Formula, c.MolecularWeight, r.Coefficient
        FROM Dissolutions r INNER JOIN Species c ON r.SpeciesID = c.ID
        WHERE r.ReagentComponentID = $id_hcl
    """)
    @test nrow(comp_rows) == 2
    @test all(ismissing,comp_rows.MolecularWeight) # species with a formula store the formula, not a weight
    @test sort(comp_rows.Formula) == ["Cl","H"]
    fetched = Dict(CHESSCore.Species(row.Name,row.Charge,row.Formula) => row.Coefficient for row in eachrow(comp_rows))
    @test fetched == dissolutions[hcl_db].products

    # get_component restores the dissociation rule -- reconstructed reagent behaves identically
    reconstructed = CHESSDatabase.get_component(id_hcl)
    @test molecular_weight(reconstructed) == molecular_weight(hcl_db)
    @test dissolution(reconstructed).products == dissolution(hcl_db).products

    # a fractional coefficient (half a water of hydration) survives the round trip
    hemi_water = CHESSCore.Species("hemi_dbtest water",0,"H2O")
    hemi_db = Solid("hemi_dbtest",missing,missing)
    set_dissolution!(hemi_db,Dissolution(Dict(H⁺=>1,Cl⁻=>1,hemi_water=>0.5)))
    id_hemi = CHESSDatabase.upload_component(hemi_db)
    reconstructed_hemi = CHESSDatabase.get_component(id_hemi)
    @test dissolution(reconstructed_hemi).products[hemi_water] == 0.5
    @test dissolution(reconstructed_hemi).products == dissolution(hemi_db).products
    @test molecular_weight(reconstructed_hemi) == molecular_weight(hemi_db)

    # a species' PubChem ID is stored on its row, outside the natural key, and restored with it
    cid_spc = CHESSCore.Species("cid_dbtest ion",1,"K";pubchemid=813)
    id_cid = CHESSDatabase.get_species_id(cid_spc)
    @test query_db("SELECT CID FROM Species WHERE ID = ?",(id_cid,))[1,1] == 813
    @test pubchemid(CHESSDatabase.get_species(id_cid)) == 813
    @test CHESSDatabase.get_species_id(CHESSCore.Species("cid_dbtest ion",1,"K")) == id_cid # same row, with or without the ID

    # a species is identified by name and charge: a later upload with another PubChem ID is a correction,
    # which keeps the ID and takes the new definition
    id_fill = CHESSDatabase.get_species_id(CHESSCore.Species("cid_dbtest fill",1,"Rb"))
    @test ismissing(query_db("SELECT CID FROM Species WHERE ID = ?",(id_fill,))[1,1])
    @test CHESSDatabase.get_species_id(CHESSCore.Species("cid_dbtest fill",1,"Rb";pubchemid=105153)) == id_fill
    @test query_db("SELECT CID FROM Species WHERE ID = ?",(id_fill,))[1,1] == 105153
    @test CHESSDatabase.get_species_id(CHESSCore.Species("cid_dbtest fill",1,"Rb";pubchemid=1)) == id_fill
    @test query_db("SELECT CID FROM Species WHERE ID = ?",(id_fill,))[1,1] == 1

    # a reagent made of one species keeps that species' ID through upload and reconstruction
    urea_db = Solid("urea_dbtest",60.056u"g/mol",1.34u"g/mL")
    set_dissolution!(urea_db,Dissolution(Dict(CHESSCore.Species("urea_dbtest",0,"CH4N2O";pubchemid=1176)=>1)))
    id_urea = CHESSDatabase.upload_component(urea_db)
    @test pubchemid(CHESSDatabase.get_component(id_urea)) == 1176
end

@testset "DB round-trip equivalence, natural-key dedup, SQL escaping, hash precision" begin
    # round-trip equality: reconstructed objects are == and hash-equal to the originals
    for r in (Solid("rt_solid",137.14u"g/mol",1.35u"g/mL"),
              Liquid("rt_liquid",18.015u"g/mol",1.0u"g/mL"),
              Gas("rt_gas",44.01u"g/mol",1.98u"g/L"),
              Solid("rt_unknown",missing,missing))
        id = CHESSDatabase.get_component_id(r)
        r2 = CHESSDatabase.get_component(id)
        @test r == r2
        @test hash(r) == hash(r2)
    end
    org = Strain("EAL_01_rt") # a strain with no registered entry is still a component
    id_org = CHESSDatabase.get_component_id(org)
    org2 = CHESSDatabase.get_component(id_org)
    @test org == org2
    @test hash(org) == hash(org2)
    @test CHESSDatabase.get_component_id(Strain("EAL_01_rt")) == id_org # one Strains row per internal name
    @test nrow(query_db("SELECT * FROM Strains WHERE Name='EAL_01_rt'")) == 1

    hplus_rt = CHESSCore.Species("H+_rt",1,"H")
    id_spc = CHESSDatabase.get_species_id(hplus_rt)
    spc2 = CHESSDatabase.get_species(id_spc)
    @test hplus_rt == spc2
    @test hash(hplus_rt) == hash(spc2)
    @test CHESSDatabase.get_species_id(Species("H+_rt",1,"H")) == id_spc # natural-key dedup on name and charge

    # a species without a formula round-trips through its stored molecular weight
    legacy_rt = CHESSCore.Species("legacy_rt",1,123.45u"g/mol")
    legacy2 = CHESSDatabase.get_species(CHESSDatabase.get_species_id(legacy_rt))
    @test legacy_rt == legacy2
    @test ismissing(CHESSCore.formula(legacy2))
    unknown_rt = CHESSCore.Species("unknown_rt",-1,missing)
    @test CHESSDatabase.get_species(CHESSDatabase.get_species_id(unknown_rt)) == unknown_rt

    # an opaque species round-trips, distinct from a species with an unregistered formula
    opaque_rt = CHESSCore.Species("opaque_rt",0,CHESSCore.opaque)
    opaque2 = CHESSDatabase.get_species(CHESSDatabase.get_species_id(opaque_rt))
    @test opaque2 == opaque_rt && CHESSCore.is_opaque(opaque2)
    @test CHESSDatabase.get_species(CHESSDatabase.get_species_id(CHESSCore.Species("opaque_rt",0,missing))) == CHESSCore.Species("opaque_rt",0,missing) # a correction of the same species

    # an opaque species keeps its average molecular weight through the database
    opaque_mw_rt = CHESSCore.Species("opaque_mw_rt",0,CHESSCore.opaque(1415.6u"g/mol"))
    opaque_mw2 = CHESSDatabase.get_species(CHESSDatabase.get_species_id(opaque_mw_rt))
    @test opaque_mw2 == opaque_mw_rt && molecular_weight(opaque_mw2) == 1415.6u"g/mol"

    # a reagent defined by a formula string, and an opaque reagent, round-trip with their dissolutions
    const global DBFormulaReagent = add_reagent!("DBFormulaReagent"; phase = :solid, display_name = "db formula reagent", formula = "C6H12O6", density = 1.2u"g/mL")
    rid = CHESSDatabase.get_component_id(DBFormulaReagent)
    reagent2 = CHESSDatabase.get_component(rid)
    @test reagent2 == DBFormulaReagent
    @test CHESSCore.dissolution(reagent2) == CHESSCore.dissolution(DBFormulaReagent)
    @test CHESSCore.formula(only(keys(CHESSCore.dissolution(reagent2).products))) == Dict(:C=>6,:H=>12,:O=>6)
    const global DBOpaqueReagent = add_reagent!("DBOpaqueReagent"; phase = :solid, display_name = "db opaque reagent", opaque = true, density = 1.0u"g/mL")
    oid = CHESSDatabase.get_component_id(DBOpaqueReagent)
    @test CHESSCore.is_opaque(only(keys(CHESSCore.dissolution(CHESSDatabase.get_component(oid)).products)))
    const global DBOpaqueMassReagent = add_reagent!("DBOpaqueMassReagent"; phase = :solid, display_name = "db opaque mass reagent", opaque = true, molar_mass = 250.0u"g/mol", density = 1.0u"g/mL")
    omid = CHESSDatabase.get_component_id(DBOpaqueMassReagent)
    omreagent = CHESSDatabase.get_component(omid)
    @test omreagent == DBOpaqueMassReagent
    @test CHESSCore.dissolution(omreagent) == CHESSCore.dissolution(DBOpaqueMassReagent)

    # same name and charge with a different formula is the same species, corrected
    @test CHESSDatabase.get_species_id(Species("H+_rt",1,"H2")) == id_spc

    # natural-key dedup: re-uploading the identical reagent/chemical/strain reuses the same row
    s_dedup = Solid("dedup_test",137.14u"g/mol",1.35u"g/mL")
    id1 = CHESSDatabase.get_component_id(s_dedup)
    id2 = CHESSDatabase.get_component_id(s_dedup)
    @test id1 == id2
    @test nrow(query_db("SELECT * FROM Reagents WHERE Name='dedup_test'")) == 1

    # ...but a Solid and Liquid sharing a name are still distinct rows
    s_distinct = Solid("distinct_test",1.0u"g/mol",1.0u"g/mL")
    l_distinct = Liquid("distinct_test",1.0u"g/mol",1.0u"g/mL")
    @test CHESSDatabase.get_component_id(s_distinct) != CHESSDatabase.get_component_id(l_distinct)

    # SQL escaping: names/comments containing apostrophes no longer break upload
    apostrophe_solid = Solid("O'Brien's reagent",137.14u"g/mol",1.35u"g/mL")
    id_ap = CHESSDatabase.get_component_id(apostrophe_solid)
    @test CHESSDatabase.get_component(id_ap) == apostrophe_solid

    apostrophe_org = Strain("Strep's test'genus str'ain")
    id_ap_org = CHESSDatabase.get_component_id(apostrophe_org)
    @test CHESSDatabase.get_component(id_ap_org) == apostrophe_org

    @test_nowarn upload(record_read!,main_room,Observation("it's a test observation with an apostrophe"))

    # hash-precision: a Stock whose hash exceeds typemax(Int64) still dedupes exactly via the
    # BLOB hex-literal encoding (sql_hash_literal), not a lossy bare numeric literal
    big_stock = nothing
    for i in 1:2000
        cand = i*u"g"*Solid("stockhash$i",100.0u"g/mol",1.0u"g/mL")
        if hash(cand) > typemax(Int64)
            big_stock = cand
            break
        end
    end
    @test !isnothing(big_stock)
    sid1 = cache(big_stock)
    sid2 = cache(big_stock)
    @test sid1 == sid2

    # parameterized queries: a name containing a SQL comment sequence and a semicolon-separated
    # statement attempt round-trips as inert data instead of being interpreted as SQL
    injection_solid = Solid("x'; DROP TABLE Reagents; --",100.0u"g/mol",1.0u"g/mL")
    id_inj = CHESSDatabase.get_component_id(injection_solid)
    @test CHESSDatabase.get_component(id_inj) == injection_solid
    @test nrow(query_db("SELECT * FROM Reagents")) > 0 # table was not dropped

    injection_org = Strain("Robert'); DROP TABLE Strains; --")
    id_inj_org = CHESSDatabase.get_component_id(injection_org)
    @test CHESSDatabase.get_component(id_inj_org) == injection_org
    @test nrow(query_db("SELECT * FROM Strains")) > 0 # table was not dropped

    @test_nowarn upload(record_read!,main_room,Observation("obs'; DROP TABLE Reads; --"))

    # missing -> NULL: bound `missing` parameters store real SQL NULLs, not the string "NULL"
    missing_solid = Solid("missing_fields_test",missing,missing)
    id_missing = CHESSDatabase.get_component_id(missing_solid)
    row = query_db("SELECT * FROM Reagents WHERE ComponentID = ?",(id_missing,))
    @test nrow(row) == 1
    @test ismissing(row[1,"MolecularWeight"])
    @test ismissing(row[1,"Density"])
    @test ismissing(row[1,"CID"])
    @test CHESSDatabase.get_component(id_missing) == missing_solid
end

@testset "barcode_queries" begin
    # bc2 (assigned to plate1) / bc (unassigned) are already built in build_test_database.jl
    fetched = get_barcode(barcode(bc2))
    @test name(fetched) == name(bc2)
    @test location_id(fetched) == location_id(plate1)

    all_bcs = CHESSDatabase.get_all_barcodes(location_id(plate1))
    @test any(b -> barcode(b) == barcode(bc2), all_bcs)

    @test length(CHESSDatabase.get_all_barcodes(location_id(plate1);return_limit=1)) == 1

    @test_throws ErrorException get_barcode("not-a-real-barcode")
end

@testset "Barcode assign variants" begin
    fresh = Barcode(string(UUIDs.uuid4()),"variant-test")
    assign_barcode!(fresh,plate1)
    @test location_id(fresh) == location_id(plate1)
    @test_throws ErrorException assign_barcode!(fresh,main_room) # already assigned elsewhere

    # non-mutating variant returns a copy, leaves the original argument untouched
    fresh2 = Barcode(string(UUIDs.uuid4()),"variant-test-2")
    copied = assign_barcode(fresh2,plate1)
    @test location_id(copied) == location_id(plate1)
    @test ismissing(location_id(fresh2))
end

@testset "Run(::Location,...) constructor" begin
    r = Run(plate1,exp_id,[1,2],[3,4])
    @test location_id(r) == location_id(plate1)
    @test CHESSDatabase.experiment_id(r) == exp_id
    @test CHESSDatabase.controls(r) == [1,2]
    @test CHESSDatabase.blanks(r) == [3,4]
end

@testset "experiment_run_queries" begin
    @test CHESSDatabase.parse_int_string("") == Int64[]
    @test CHESSDatabase.parse_int_string("1,2,3") == [1,2,3]

    fetched = get_run(run_id)
    @test location_id(fetched) == location_id(testrun)
    @test CHESSDatabase.experiment_id(fetched) == CHESSDatabase.experiment_id(testrun)
    @test CHESSDatabase.controls(fetched) == CHESSDatabase.controls(testrun)
    @test CHESSDatabase.blanks(fetched) == CHESSDatabase.blanks(testrun)

    all_runs = get_all_runs(CHESSDatabase.experiment_id(testrun))
    @test any(r -> location_id(r)==location_id(testrun) && CHESSDatabase.controls(r)==CHESSDatabase.controls(testrun), all_runs)

    @test CHESSDatabase.get_last_experiment_id() >= CHESSDatabase.experiment_id(testrun)
    @test CHESSDatabase.get_last_run_id() >= run_id
end

@testset "CHESSExperiments fusion: Designs / RunAssignments" begin
    matrix = DataFrames.DataFrame(carbon_source = ["glucose", "acetate"])
    layout = DataFrames.DataFrame(
        well = ["A1", "A2", "A3"], row = [1, 1, 1], col = [1, 2, 3],
        run = [true, true, false], positive = [false, false, true], negative = [false, false, false],
        run_index = Union{Int,Missing}[1, 2, missing],
        labware = Union{String,Missing}["plate1", "plate1", "plate1"],
        location_id = Union{Int,Missing}[missing, missing, missing],
        metadata = [Dict{Symbol,Any}(), Dict{Symbol,Any}(), Dict{Symbol,Any}()],
    )
    experiment = CHESSExperiments.Experiment(
        matrix; name = "growth_curve", metadata = Dict(:layout => layout, :incubation_hours => 24, :qc_methods => [:gp_correction]),
    )

    design_id = upload_design(experiment, exp_id)
    fetched = get_design(design_id)
    @test CHESSExperiments.get_parameter(fetched, :name) == "growth_curve"
    @test fetched.design.carbon_source == matrix.carbon_source
    @test fetched.metadata[:incubation_hours] == 24
    @test fetched.metadata[:qc_methods] == ["gp_correction"] # round-tripped through JSON as strings, not Symbols
    fetched_layout = CHESSExperiments.layout(fetched)
    @test nrow(fetched_layout) == 3
    @test fetched_layout.well == layout.well
    @test fetched_layout.run == layout.run
    @test fetched_layout.positive == layout.positive
    @test collect(skipmissing(fetched_layout.run_index)) == [1, 2]

    real_well = plate1[1, 1]
    commit_run_location!(design_id, "plate1", "A1", location_id(real_well))

    refetched_layout = CHESSExperiments.layout(get_design(design_id))
    a1_row = only(eachrow(refetched_layout[refetched_layout.well.=="A1", :]))
    @test a1_row.location_id == location_id(real_well) # the fusion point: a real CHESSCore.Location id
    a3_row = only(eachrow(refetched_layout[refetched_layout.well.=="A3", :]))
    @test ismissing(a3_row.location_id) # never committed
    @test a3_row.positive
end

@testset "db_utils misc" begin
    @test CHESSDatabase.query_join_vector(["a","b"]) == ("(?,?)", ("a","b"))

    now_value = Dates.now()
    @test abs(julia_time(db_time(now_value)) - now_value) < Dates.Millisecond(2)

    attrs = get_all_attributes()
    @test nrow(attrs) > 0
    @test "Temperature" in attrs.Attribute

    # 1-arg, no-params forms -- confirmed dead in production call sites (everything else uses the
    # parameterized 2-arg form) but still part of the public connection interface
    @test execute_db("SELECT 1") isa Any # just confirm it doesn't throw
    @test nrow(query_db("SELECT 1 AS x")) == 1
end

@testset "encumbrances: get_all_encumbrances / get_encumbrance_completion" begin
    @test CHESSDatabase.get_all_encumbrances(protocol1_id) == collect(enc_move1:enc_move5)
    @test CHESSDatabase.get_all_encumbrances(protocol2_id) == [enc_transfer2,enc_move6]

    completion = CHESSDatabase.get_encumbrance_completion([enc_move1,enc_transfer2])
    @test completion[completion.EncumbranceID.==enc_move1,:IsComplete][1] == true
    @test completion[completion.EncumbranceID.==enc_transfer2,:IsComplete][1] == false
end

@testset "encumbrances: get_all_protocols / get_protocol_status" begin
    protocols = CHESSDatabase.get_all_protocols()
    @test protocol1_id in protocols.ProtocolID
    @test protocol2_id in protocols.ProtocolID
    @test protocols[protocols.ProtocolID.==protocol1_id,:Name][1] == "test_protocol"
    @test protocols[protocols.ProtocolID.==protocol1_id,:ExperimentID][1] == protocol1_exp_id
    @test protocols[protocols.ProtocolID.==protocol2_id,:Name][1] == "bufandisimo"

    status = CHESSDatabase.get_protocol_status([protocol1_id,protocol2_id])
    row1 = status[status.ProtocolID.==protocol1_id,:]
    @test row1.Total[1] == 12
    @test row1.Complete[1] == 1
    row2 = status[status.ProtocolID.==protocol2_id,:]
    @test row2.Total[1] == 2
    @test row2.Complete[1] == 0
end

@testset "encumbrances: get_encumbered_* getters" begin
    transfer = CHESSDatabase.get_encumbered_transfer(enc_transfer1)
    @test transfer.Source[1] == location_id(w2)
    @test transfer.Destination[1] == location_id(w1)
    @test transfer.Quantity[1] == ustrip(20u"g")
    @test transfer.Unit[1] == string(unit(20u"g"))

    movement = CHESSDatabase.get_encumbered_movement(enc_move1)
    @test movement.Parent[1] == location_id(shelf1)
    @test movement.Child[1] == location_id(plate1)

    humidity = quantity(Humidity(43u"percent"))
    env = CHESSDatabase.get_encumbered_environment_attribute(enc_env1)
    @test env.LocationID[1] == location_id(jensen_lab)
    @test env.Attribute[1] == "Humidity"
    @test env.Value[1] == ustrip(humidity)
    @test env.Unit[1] == string(unit(humidity))

    lock_on = CHESSDatabase.get_encumbered_lock(enc_lock1)
    @test lock_on.LocationID[1] == location_id(plate1)
    @test lock_on.Lock[1] == 1
    lock_off = CHESSDatabase.get_encumbered_lock(enc_lock2)
    @test lock_off.Lock[1] == 0

    act1 = CHESSDatabase.get_encumbered_activity(enc_activity1).Activate[1]
    act2 = CHESSDatabase.get_encumbered_activity(enc_activity2).Activate[1]
    @test act1 != act2
end

@testset "encumbrances: get_encumbrance_operation / isa_encumbered_*" begin
    @test CHESSDatabase.get_encumbrance_operation(enc_transfer1) == CHESSDatabase.get_encumbered_transfer
    @test CHESSDatabase.get_encumbrance_operation(enc_move1) == CHESSDatabase.get_encumbered_movement
    @test CHESSDatabase.get_encumbrance_operation(enc_env1) == CHESSDatabase.get_encumbered_environment_attribute
    @test CHESSDatabase.get_encumbrance_operation(enc_lock1) == CHESSDatabase.get_encumbered_lock
    @test CHESSDatabase.get_encumbrance_operation(enc_activity1) == CHESSDatabase.get_encumbered_activity
    @test_throws ErrorException CHESSDatabase.get_encumbrance_operation(-1)

    @test CHESSDatabase.isa_encumbered_transfer(enc_transfer1) == true
    @test CHESSDatabase.isa_encumbered_transfer(enc_move1) == false
    @test CHESSDatabase.isa_encumbered_movement(enc_move1) == true
    @test CHESSDatabase.isa_encumbered_movement(enc_transfer1) == false
    @test CHESSDatabase.isa_encumbered_environment_attribute(enc_env1) == true
    @test CHESSDatabase.isa_encumbered_environment_attribute(enc_move1) == false
    @test CHESSDatabase.isa_encumbered_lock(enc_lock1) == true
    @test CHESSDatabase.isa_encumbered_lock(enc_move1) == false
    @test CHESSDatabase.isa_encumbered_activity(enc_activity1) == true
    @test CHESSDatabase.isa_encumbered_activity(enc_move1) == false
end

@testset "encumbrances: get_encumbrance_status" begin
    status = CHESSDatabase.get_encumbrance_status(protocol1_id)
    @test nrow(status) == 12
    @test status[status.EncumbranceID.==enc_transfer1,:Operation][1] == "Transfer"
    @test status[status.EncumbranceID.==enc_move1,:Operation][1] == "Movement"
    @test status[status.EncumbranceID.==enc_env1,:Operation][1] == "Environment Attribute"
    @test status[status.EncumbranceID.==enc_lock1,:Operation][1] == "Lock"
    @test status[status.EncumbranceID.==enc_activity1,:Operation][1] == "Activity"
    @test status[status.EncumbranceID.==enc_move1,:IsComplete][1] == true
    @test status[status.EncumbranceID.==enc_move2,:IsComplete][1] == false
end

IncapableReaderKind = test_instrument("IncapableReaderX") # no head, so it performs nothing

@testset "Instrument: capability gate lives in CHESSCore, attribution in CHESSDatabase" begin
    @test location_id(reader1) isa Integer
    @test move_into! in performable_operations(reader1)
    @test record_read! in performable_operations(reader1)
    @test :Absorbance in readable_types(reader1) # descriptive only -- not enforced (Fluorescence/qualitative reads succeed too, see below)

    incapable=generate_location(IncapableReaderKind,"Incapable Reader")

    # the gate fires inside the CHESSCore operation function itself (via upload()'s fun(args...;instrument=instrument)),
    # not inside upload_read/upload_environment_attribute/etc.
    @test_throws ArgumentError upload(record_read!,w2,Fluorescence(50u"percent");instrument=incapable)
    @test_throws ArgumentError upload(set_attribute!,jensen_lab,Temperature(1u"°C");instrument=incapable)
    @test_throws ArgumentError upload(transfer!,w2,w1,0.001u"g";instrument=incapable)

    # readable_types is descriptive-only now -- a Fluorescence read via reader1 (whose readable_types
    # only lists :Absorbance) succeeds anyway, since only performable_operations gates
    @test_nowarn upload(record_read!,w2,Fluorescence(50u"percent");instrument=reader1)

    # capable operation/read succeed without error (already exercised in build_test_database.jl;
    # confirm here that they actually persisted with the right InstrumentID/InstrumentTime)
    transfer_row = CHESSDatabase.query_db("SELECT InstrumentID FROM Transfers WHERE InstrumentID = ? LIMIT 1",(location_id(reader1),))
    @test nrow(transfer_row) == 1
    env_row = CHESSDatabase.query_db("SELECT InstrumentID FROM EnvironmentAttributes WHERE InstrumentID = ? LIMIT 1",(location_id(reader1),))
    @test nrow(env_row) == 1
    move_row = CHESSDatabase.query_db("SELECT InstrumentID FROM Movements WHERE InstrumentID = ? LIMIT 1",(location_id(reader1),))
    @test nrow(move_row) == 1
    read_row = CHESSDatabase.query_db("SELECT InstrumentID FROM Reads WHERE InstrumentID = ? LIMIT 1",(location_id(reader1),))
    @test nrow(read_row) == 1
end

@testset "Instrument: reads -- multiplicity, Unknown/missing, reconstruction" begin
    # w2 accumulates: 2 Absorbance + 1 ColorimetricResult (build_test_database.jl) + 1 Fluorescence
    # (the previous testset's capability-gate check) -- none collapse.
    @test length(reads(w2)) == 4
    absorbance_reads = reads(w2,:Absorbance)
    @test length(absorbance_reads) == 2
    @test issorted(read_time.(absorbance_reads))
    @test CHESSCore.value.(absorbance_reads) == [90.0,95.0]

    w1_reads = reads(w1)
    @test any(r -> isunknown(CHESSCore.value(r)),w1_reads)
    @test any(r -> ismissing(CHESSCore.value(r)),w1_reads)

    fresh = reconstruct_location(location_id(w2))
    @test length(reads(fresh)) == 4
    @test issorted(read_time.(reads(fresh,:Absorbance)))
    @test CHESSCore.value.(reads(fresh,Absorbance)) == [90.0,95.0]
end

# Units from CHESSCore.JensenLabUnits (OD, RFU, xg) are stored as strings and must parse back on
# reconstruction -- Unitful.uparse doesn't search them unless told to.
const JensenUnitsOD = add_read_kind!(:JensenUnitsOD; unit=u"OD")
const JensenUnitsRFU = add_read_kind!(:JensenUnitsRFU; unit=u"RFU")
const JensenUnitsCentrifugation = add_attribute_kind!(:JensenUnitsCentrifugation, u"xg")

@testset "julia_time accepts whole-second Unix times" begin
    @test julia_time(1700000000) == DateTime(2023,11,14,22,13,20)
    @test julia_time(1700000000) == julia_time(1700000000.0)

    w = generate_location(WP96, "whole-second read well")[1,1]
    upload(record_read!, w, JensenUnitsOD(0.1u"OD", DateTime(2024,1,1,12,0,0)))
    CHESSDatabase.execute_db("UPDATE Reads SET InstrumentTime = CAST(InstrumentTime AS INTEGER) WHERE LocationID = ?", (location_id(w),))
    fresh = reconstruct_location(location_id(w))
    @test read_time(only(reads(fresh, JensenUnitsOD))) == DateTime(2024,1,1,12,0,0)
end

@testset "Reads and attributes in JensenLabUnits reconstruct" begin
    w = generate_location(WP96, "jensen units well")[1,1]
    upload(record_read!, w, JensenUnitsOD(0.42u"OD"))
    upload(record_read!, w, JensenUnitsRFU(1500u"RFU"))
    upload(set_attribute!, w, JensenUnitsCentrifugation(3000u"xg"))
    fresh = reconstruct_location(location_id(w))
    @test CHESSCore.quantity(only(reads(fresh, JensenUnitsOD))) == 0.42u"OD"
    @test CHESSCore.quantity(only(reads(fresh, JensenUnitsRFU))) == 1500u"RFU"
    @test CHESSCore.quantity(attributes(fresh)[:JensenUnitsCentrifugation]) == 3000u"xg"
end

@testset "update(...; replace/insert) rolls back its ledger row on failure" begin
    ur_bottle = generate_location(Bottle1L,"update rollback bottle")
    deposit!(ur_bottle[1,1],500u"mL"*rgt"water")
    cache(ur_bottle[1,1])
    ur_plate = generate_location(WP96,"update rollback plate")
    ur_src, ur_dst, ur_empty = ur_bottle[1,1], ur_plate[1,1], ur_plate[1,2]
    t = upload(transfer!,ur_src,ur_dst,10u"µL")
    s = get_sequence_id(t)
    dst_volume() = uconvert(u"µL",quantity(stock(reconstruct_location(location_id(ur_dst)))))
    n_ledger_rows() = nrow(CHESSDatabase.query_db("SELECT ID FROM Ledger"))

    n_rows, last_seq = n_ledger_rows(), get_last_sequence_id()
    # a replacement of a different operation type fails, and leaves the slot's transfer in place
    @test_throws ErrorException update(set_attribute!,ur_plate,Temperature(20u"°C");replace=s)
    @test n_ledger_rows() == n_rows
    @test isapprox(dst_volume(),10u"µL")
    # replacing a slot past the end fails before writing anything
    @test_throws ErrorException update(transfer!,ur_src,ur_dst,1u"µL";replace=last_seq+100)
    @test n_ledger_rows() == n_rows
    # an insert whose operation fails doesn't renumber the ledger
    @test_throws Exception update(transfer!,ur_empty,ur_dst,5u"µL";insert=s)
    @test get_last_sequence_id() == last_seq
    @test get_sequence_id(t) == s
    # a valid replacement is recorded at the same slot
    l = update(transfer!,reconstruct_location(location_id(ur_src)),reconstruct_location(location_id(ur_dst)),20u"µL";replace=s)
    @test get_sequence_id(l) == s
    @test isapprox(dst_volume(),20u"µL")
    @test_throws ArgumentError update(transfer!,ur_src,ur_dst,1u"µL";replace=s,insert=s)
end

@testset "Instrument: qualitative reads round-trip (constrained + free-text)" begin
    colorimetric = only(reads(w2,:ColorimetricResult))
    @test CHESSCore.value(colorimetric) == "Positive"
    @test CHESSCore.quantity(colorimetric) == "Positive"

    fresh = reconstruct_location(location_id(w2))
    colorimetric_fresh = only(reads(fresh,:ColorimetricResult))
    @test CHESSCore.value(colorimetric_fresh) == "Positive"

    observation_values = CHESSCore.value.(reads(main_room,:Observation))
    @test "test_comment" in observation_values
    @test "it's a test observation with an apostrophe" in observation_values
    fresh_room = reconstruct_location(location_id(main_room))
    @test "test_comment" in CHESSCore.value.(reads(fresh_room,:Observation))
end

@testset "get_instrument_settings" begin
    settings = get_instrument_settings(location_id(reader1))
    @test settings[settings.Setting.=="Gain",:Value][1] == "2.0"
    @test settings[settings.Setting.=="Filter",:Value][1] == "GFP"

    # resolve as of the sequence position right after the first Gain revision, before the second --
    # confirms multi-revision resolution actually picks the revision in effect at the requested point,
    # not just always the latest. Resolved via get_sequence_id(gain1_ledger_id) rather than a cached
    # SequenceID, since test_cache_repair.jl's insert_ledger calls (which run between the fixture build
    # and this testset) shift SequenceIDs for earlier entries -- LedgerID is immutable, SequenceID isn't.
    old_settings = get_instrument_settings(location_id(reader1),get_sequence_id(gain1_ledger_id))
    @test old_settings[old_settings.Setting.=="Gain",:Value][1] == "1.5"
    @test nrow(old_settings[old_settings.Setting.=="Filter",:]) == 0 # Filter didn't exist yet at this point
end

@testset "Instrument capability persists through reconstruction" begin
    # An instrument is a Labware of an instrument product; its capability is data on the product's heads, so it
    # survives reconstruction.
    n,t = get_location_info(location_id(reader1))
    @test t(location_id(reader1),n) isa CHESSCore.Labware

    reconstructed = reconstruct_location(location_id(reader1))
    @test reconstructed isa CHESSCore.Labware
    @test product(reconstructed) === product(reader1)
    @test name(reconstructed) == "Plate Reader 1"
    @test is_capable(reconstructed)
    @test move_into! in performable_operations(reconstructed)
end

# last: backfill_observations inserts ledger entries, shifting the sequence ids earlier tests hard-code
include("test_observations.jl")
include("test_forward_tracing.jl")
include("test_discard.jl")
include("test_upload_group.jl")
include("test_location_queries.jl")
include("test_rename.jl")

# the reconstruction code against its frozen original on generated ledgers (uses its own databases)
include("equivalence/test_equivalence.jl")
include("test_local_queries.jl")
include("test_transfer_closure.jl")
include("test_local_series.jl")
include("test_depth.jl")
include("test_reconstruct_contents_order.jl")
include("test_reconstruct_contents_downstream.jl")
include("test_history.jl")
include("test_unset_cache.jl")
include("test_history_contents.jl")
include("test_history_encumbrances.jl")
include("test_ticks.jl")
include("test_bulk.jl")
include("test_sterility.jl")
include("test_selection.jl")
include("test_readonly.jl")
include("test_barcode_events.jl")
include("test_batched_content_cache.jl")
include("test_void.jl")
include("test_planned_reads.jl")
include("test_viability_reads.jl")
include("test_void_facets.jl")

include("test_completed_encumbrances.jl")

include("test_well_order.jl")

# defines a recording query_db for the rest of the run, so it is the last file; it runs on the shared database, before it is removed
include("test_deep_chain_routing.jl")

rm(file)
