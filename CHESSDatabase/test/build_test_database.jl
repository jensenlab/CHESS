using CHESSCore, CHESSDatabase, Test, Unitful, UUIDs, SQLite, DataFrames,Dates

file="./test_db.db"
if isfile(file)
    rm(file)
end
create_db(file)
connect_SQLite(file)


#### set up a test lab
module TestChemOrg
using CHESSCore, Unitful
const water = add_reagent!("water"; phase = :liquid, molar_mass = 18.015u"g/mol", density = 1.00u"g/mL", pubchemid = 962)
const glycerol = add_reagent!("glycerol"; phase = :liquid)
const paba = add_reagent!("paba"; phase = :solid, display_name = "4-aminobenzoic acid", molar_mass = 137.14u"g/mol", density = 1.35u"g/mL", pubchemid = 978)
const iron_nitrate = add_reagent!("iron_nitrate"; phase = :solid, display_name = "Iron Nitrate", molar_mass = 179.86u"g/mol", pubchemid = 9815404)
const lb = add_reagent!("lb"; phase = :solid, display_name = "LB Broth")

end

# strains are registry entries; the database stores only their names
CHESSCore.register!(Taxon("Examplococcus_alpha";scientific_name="Examplococcus alpha"))
CHESSCore.register!(Taxon("Examplococcus_beta";scientific_name="Examplococcus beta"))
CHESSCore.register!(StrainEntry("EAL_01";taxon="Examplococcus_alpha",display_name="Examplococcus alpha 01"))
CHESSCore.register!(StrainEntry("EBE_01";taxon="Examplococcus_beta",display_name="Examplococcus beta 01"))

CHESSCore.register_lab(TestChemOrg)

const Temperature = add_attribute_kind!(:Temperature, u"°C")
const Pressure = add_attribute_kind!(:Pressure, u"atm")
const LinearShaking = add_attribute_kind!(:LinearShaking, u"Hz")
const Oxygen = add_attribute_kind!(:Oxygen, u"percent")
const Humidity = add_attribute_kind!(:Humidity, u"percent")


# Products are test fixtures; places with no modeled structure are plain locations.
include("product_fixtures.jl")
const WP96 = test_grid_labware("WP96",8,12,"200 µL")
const Bottle1L = test_grid_labware("Bottle1L",1,1,"1000 mL")
const PabaBottle = test_grid_labware("PabaBottle",1,1,"50 mL")
const Well200 = 200u"µL"
const Well1000000 = 1000u"mL"

jensen_lab=generate_location("Jensen Lab")
main_room=generate_location("Main Room")
culture_room=generate_location("Culture Room")
robot_room=generate_location("Robot Room")
incubator1=generate_location("Upper Incubator")
incubator2=generate_location("Lower Incubator")
shelf1=generate_location("Upper Shelf")
shelf2=generate_location("Middle Shelf")
shelf3=generate_location("Lower Shelf")
shelf4=generate_location("Middle Shelf")
biospa1=generate_location("Biospa 1")
dr1=generate_location("Drawer 1")
dr2=generate_location("Drawer 2")
dr3=generate_location("Drawer 3")
dr4=generate_location("Drawer 4")
l1=generate_location("Left")
l2=generate_location("Left")
l3=generate_location("Left")
l4=generate_location("Left")
r1=generate_location("Right")
r2=generate_location("Right")
r3=generate_location("Right")
r4=generate_location("Right")




b1=generate_location(Bottle1L)
b2=generate_location(PabaBottle,"Paba")
plate1=generate_location(WP96)
box1=generate_location(DbTestRack,"Freezer Box 1")


upload(set_attribute!,jensen_lab,Temperature(25u"°C"))
upload(set_attribute!,jensen_lab,Pressure(1u"atm"))
upload(set_attribute!,biospa1,Temperature(37u"°C"))
upload(set_attribute!,incubator1,Temperature(37u"°C"))

cache(jensen_lab)
upload(set_attribute!,jensen_lab,Temperature(missing))

upload(lock!,main_room)
upload(unlock!,main_room)
upload(toggle_lock!,jensen_lab)
upload(toggle_lock!,jensen_lab)

upload(activate!,main_room)
upload(deactivate!,main_room)
upload(toggle_activity!,main_room)


upload(move_into!,jensen_lab,main_room)
upload(move_into!,jensen_lab,culture_room)
upload(move_into!,jensen_lab,robot_room)
upload(move_into!,culture_room,incubator1)
upload(move_into!,culture_room,incubator2)
upload(move_into!,incubator1,shelf1,true)
upload(move_into!,incubator1,shelf2,true)
upload(move_into!,incubator1,shelf3,true)
upload(move_into!,robot_room,biospa1)
upload(move_into!,biospa1,dr1,true)
upload(move_into!,biospa1,dr2,true)
upload(move_into!,biospa1,dr3,true)
upload(move_into!,biospa1,dr4,true)
upload(move_into!,dr1,l1,true)
upload(move_into!,dr1,r1,true)
upload(move_into!,dr2,l2,true)
upload(move_into!,dr2,r2,true)
upload(move_into!,dr3,l3,true)
upload(move_into!,dr3,r3,true)
upload(move_into!,dr4,l4,true)
upload(move_into!,dr4,r4,true)
upload(move_into!,main_room,b1)
upload(move_into!,main_room,b2)
upload(move_into!,main_room,plate1)


upload(set_attribute!,jensen_lab,Temperature(25u"°C"))


w1=b1[1,1]

w2=b2[1,1]

deposit!(w2,50u"g"*rgt"paba")
deposit!(w1,500u"mL"*rgt"water" + 2u"g" *rgt"iron_nitrate")
deposit!(w1,1u"OD*mL"*org"EAL_01")
cache(w1)
cache(w2)

upload(transfer!,w2,w1,5u"g")
upload(transfer!,w1,plate1[1,1],100u"µL")


const Observation = add_read_kind!(:Observation)

upload(record_read!,main_room,Observation("test_comment")) # replaces the old Tags system -- a location-scoped, qualitative, free-text observation (no instrument -- a human note)

bc=Barcode(string(UUIDs.uuid4()),"lazy_blue_poodle")
upload_barcode(bc)

bc2=Barcode(string(UUIDs.uuid4()),"nasty_green_baboon")
upload_barcode(bc2)

upload(assign_barcode!,bc2,plate1)


exp_id =upload_experiment("test_experiment","Ben")

testrun = Run(1,exp_id,[2,3,4],[5,6,7])
run_id = upload_run(testrun)

p_id=upload_protocol(exp_id,"test_protocol")
protocol1_id = p_id
protocol1_exp_id = exp_id
enc_move1 = encumber( p_id , move_into!,shelf1,plate1)

enc_move2 = encumber( p_id , move_into!,l1,plate1)
enc_move3 = encumber( p_id , move_into!,main_room,plate1)
enc_transfer1 = encumber( p_id , transfer!,w2,w1,20u"g")
enc_env1 = encumber( p_id , set_attribute!,jensen_lab,Humidity(43u"percent"))
enc_lock1 = encumber( p_id , CHESSCore.lock!,plate1)
enc_lock2 = encumber( p_id , CHESSCore.unlock!,plate1)
enc_activity1 = encumber( p_id , toggle_activity!,plate1)
enc_activity2 = encumber( p_id , toggle_activity!,plate1)
enc_env2 = encumber( p_id , set_attribute!,jensen_lab,Humidity(40u"percent"))
enc_move4 = encumber( p_id , move_into!,jensen_lab,b1)
enc_move5 = encumber( p_id , move_into!,l1,plate1,true) # exercises encumber_movement's lock branch
CHESSCore.unlock!(plate1) # undo the in-memory lock so later fixture moves of plate1 aren't blocked
encumber_cache(get_last_encumbrance_id(p_id),plate1)

exp_id = upload_experiment("bufanda","Ben")

p_id=upload_protocol(exp_id,"bufandisimo")
protocol2_id = p_id
protocol2_exp_id = exp_id

enc_transfer2 = encumber( p_id , transfer!,w1,plate1[4,8],100u"µL")
enc_move6 = encumber( p_id , move_into!,culture_room,plate1)
CHESSDatabase.upload_encumbrance_completion(1,get_last_ledger_id())

const Absorbance = add_read_kind!(:Absorbance; unit=u"percent") # NOTE: u"OD" would be the natural unit here, but Unitful.uparse (used by
# reconstruct_reads!, mirroring reconstruct_attributes!'s existing pattern) can't resolve custom
# lab-registered units like OD without an explicit unit_context -- a pre-existing gap shared with
# reconstruct_attributes.jl/reconstruct_contents.jl, not something introduced by this feature. Using a
# standard unit here sidesteps it rather than fixing that pre-existing, unrelated bug in this pass.
const Fluorescence = add_read_kind!(:Fluorescence; unit=u"percent")
const ColorimetricResult = add_read_kind!(:ColorimetricResult; allowed_values=["Positive","Negative"]) # qualitative, constrained

# A plate reader whose head performs the operations the tests attribute to an instrument and reads Absorbance.
PlateReaderModelX = test_instrument("PlateReaderModelX","PlateReaderHeadX";operations=["move_into!","transfer!","set_attribute!","record_read!"],reads=["Absorbance"])

reader1 = generate_location(PlateReaderModelX,"Plate Reader 1")

upload(transfer!,w2,w1,1u"g";instrument=reader1)
upload(set_attribute!,jensen_lab,Temperature(30u"°C");instrument=reader1)
upload(move_into!,main_room,box1;instrument=reader1)

upload(record_read!,w2,Absorbance(90u"percent",Dates.now());instrument=reader1)
upload(record_read!,w2,Absorbance(95u"percent",Dates.now()+Dates.Second(5));instrument=reader1) # second read of the same kind/well -- reads never collapse
upload(record_read!,w1,Absorbance(CHESSCore.Unknown);instrument=reader1) # instrument attempted this and got an indeterminate result
upload(record_read!,w1,Absorbance(missing);instrument=reader1) # in scope for the batch, no result
upload(record_read!,w2,ColorimetricResult("Positive");instrument=reader1) # qualitative read, same instrument (readable_types is descriptive-only now -- no gate on the specific ReadKind)

gain1_ledger_id = upload_instrument_setting(reader1,"Gain",1.5) # LedgerID is immutable even if a later insert_ledger/replace_ledger shifts SequenceIDs -- see get_instrument_settings's testset
upload_instrument_setting(reader1,"Gain",2.0) # second revision of the same setting
upload_instrument_setting(reader1,"Filter","GFP") # non-numeric setting value


st2 = generate_location(WP96, "test single namer")

well_check = get_all_within(st2, Well)

println("n_wells = $(length(well_check))")



#reconstruct_location(collect(25:30))
#=
@time reconstruct_location(collect(25:30))

@time reconstruct_location(collect(25:30);cache_results=true)

@time reconstruct_location(collect(25:30))
=#
