# Product/attribute/chemical registrations plus an uncommitted (in-memory only) location tree, shared by
# every DB-free testset in runtests.jl. Locations are built with `build_location` and plain mutating calls
# (`move_into!`/`set_attribute!`), since none of the properties these fixtures are used to test (occupancy,
# containment, product identity, environment inheritance) depend on the location being committed to a
# real database.
#
# Registrations throw when a name is registered twice, so this file is the single place that declares them.

#### set up a test lab
module TestChemOrg
using CHESSCore, Unitful
const water = add_reagent!("water"; phase = :liquid, molar_mass = 18.015u"g/mol", density = 1.00u"g/mL", pubchemid = 962)
const glycerol = add_reagent!("glycerol"; phase = :liquid)
const paba = add_reagent!("paba"; phase = :solid, display_name = "4-aminobenzoic acid", molar_mass = 137.14u"g/mol", density = 1.35u"g/mL", pubchemid = 978)
const iron_nitrate = add_reagent!("iron_nitrate"; phase = :solid, display_name = "Iron Nitrate", molar_mass = 179.86u"g/mol", pubchemid = 9815404)
const hint_only = CHESSCore.Solid("hint only",missing,missing) # a constant without a registry entry
const lb = add_reagent!("lb"; phase = :solid, display_name = "LB Broth")

const TestHumidity = add_attribute_kind!(:TestHumidity, u"percent")
const TestpH = add_read_kind!(:TestpH)
const TestNa⁺ = add_species!("TestNa⁺"; display_name = "TestNa+", charge = 1, molar_mass = 22.99u"g/mol")
const TestCa²⁺ = add_species!("TestCa²⁺"; display_name = "TestCa2+", charge = 2, molar_mass = 40.08u"g/mol")
const TestH2PO4⁻ = add_species!("TestH2PO4⁻"; display_name = "TestH2PO4-", charge = -1, molar_mass = 96.99u"g/mol")
const TestSO4²⁻ = add_species!("TestSO4²⁻"; display_name = "TestSO4 2-", charge = -2, molar_mass = 96.06u"g/mol")
const test_stock_recipe = add_stock!(:test_stock_recipe, 1u"mL" * water)
end

CHESSCore.register_lab(TestChemOrg)

# Products. Labware and instruments are products in the registry; `fixture_entry` registers one from TOML text.
function fixture_entry(E,name,text)
    mktempdir() do dir
        file = joinpath(dir,name*".toml")
        write(file,text)
        return register!(load_entry(E,file))
    end
end

# Organisms. Taxa and strains are registry entries; `org"..."` looks a strain up by name or alias.
const _doc_source = "kind = \"document\"\ndocument = \"core test fixture\"\nrevision = \"2026\"\n"
fixture_entry(Taxon,"Examplococcus_alpha","""
scientific_name = "Examplococcus alpha"
ncbi_taxon_id = 999999001
[properties.growth_temperature]
value = "37 °C"
[properties.growth_temperature.source]
$_doc_source
[properties.biosafety_level]
value = 2
[properties.biosafety_level.source]
$_doc_source
""")
fixture_entry(Taxon,"Examplococcus_beta","scientific_name = \"Examplococcus beta\"\n")
fixture_entry(StrainEntry,"EAL_01","""
display_name = "Examplococcus alpha 01"
taxon = "Examplococcus_alpha"
[[alias]]
kind = "XCC"
value = "XCC 0001"
""")
fixture_entry(StrainEntry,"EBE_01","""
display_name = "Examplococcus beta 01"
taxon = "Examplococcus_beta"
""")

const Temperature = add_attribute_kind!(:Temperature, u"°C")
const Pressure = add_attribute_kind!(:Pressure, u"atm")
const LinearShaking = add_attribute_kind!(:LinearShaking, u"Hz")
const Oxygen = add_attribute_kind!(:Oxygen, u"percent")
const Humidity = add_attribute_kind!(:Humidity, u"percent")


const _est = "kind = \"estimate\"\norigin = \"core test fixture\"\n"
function _head(name;caps="")
    group = isempty(caps) ? "" : "[capabilities]\n$caps\n[capabilities.source]\n$_est"
    fixture_entry(HeadProduct,name,"vendor='Test'\ncatalog_number='$name'\nproduct_name='$name'\n$group")
end
# a labware product with a fused grid of wells (`fused=true`) or open single slots accepting `accepts`
function _grid_product(E,name,rows,cols;capacity=nothing,fused=capacity!==nothing,accepts=String[],interfaces=String[],pitch=9,body=(50,50),env=(140,95),rotations=Int[],extra="",heads="")
    acc = isempty(accepts) ? "" : "accepts = [$(join(repr.(accepts),","))]\n"
    isempty(rotations) || (acc *= "rotations = [$(join(rotations,","))]\n")
    fused || (acc *= "[layout.slots.envelope]\nkind = \"box\"\nlength = \"$(env[1]) mm\"\nwidth = \"$(env[2]) mm\"\nheight = \"40 mm\"\n")
    ifc = isempty(interfaces) ? "" : "interfaces = [$(join(repr.(interfaces),","))]\n"
    well = capacity === nothing ? "" : "[well]\ncapacity = \"$capacity\"\n[well.source]\n$_est"
    fixed = isempty(heads) ? "" : "[layout.fixed_heads]\n$heads\n"
    fixture_entry(E,name,"""
vendor = "Test"
catalog_number = "$name"
product_name = "$name"
$ifc
[body]
[body.shape]
kind = "box"
length = "$(body[1]) mm"
width = "$(body[2]) mm"
height = "14 mm"
[body.source]
$_est
[layout]
$extra
[[layout.slots]]
builder = "grid"
origin_x = "10 mm"
origin_y = "10 mm"
pitch_x = "$(pitch) mm"
pitch_y = "$(pitch) mm"
rows = $rows
cols = $cols
fused = $fused
$acc
$fixed
[layout.source]
$_est
$well
""")
end

for n in ("TFootprint","TDrawerSeat","TRackBore")
    register!(HoldingInterface(n,"core test interface",missing,missing,(;)))
end

const TPlate96 = _grid_product(LabwareProduct,"TPlate96",8,12;capacity="200 µL",interfaces=["TFootprint"],body=(127,85))
const TPlate384 = _grid_product(LabwareProduct,"TPlate384",16,24;capacity="80 µL",interfaces=["TFootprint"],pitch=4.5,body=(127,85))
const TBottle1L = _grid_product(LabwareProduct,"TBottle1L",1,1;capacity="1000 mL")
const IronNitrateBottle = _grid_product(LabwareProduct,"IronNitrateBottle",1,1;capacity="1000 mL")
const LBBottle = _grid_product(LabwareProduct,"LBBottle",1,1;capacity="1000 mL")
const PabaBottle = _grid_product(LabwareProduct,"PabaBottle",1,1;capacity="50 mL")
const TRackTube = _grid_product(LabwareProduct,"TRackTube",1,1;capacity="1 mL",interfaces=["TRackBore"],body=(6,6))
const TTubeBox = _grid_product(LabwareProduct,"TTubeBox",8,12;accepts=["TRackBore"],env=(8,8))
const TDrawer = _grid_product(LabwareProduct,"TDrawer",1,2;accepts=["TFootprint"],interfaces=["TDrawerSeat"],pitch=130,rotations=[0,180])

# instruments: a head is the controller; an instrument is a product with that head fixed in a slot
const ThermostatHead = _head("ThermostatHead";caps="actuatable_attributes = [\"Temperature\"]")
const GateHead = _head("GateHead";caps="performable_operations = [\"move_into!\",\"transfer!\",\"set_attribute!\",\"record_read!\"]")
const THotel = _grid_product(InstrumentProduct,"THotel",4,1;fused=false,accepts=["TDrawerSeat"],pitch=300,
    extra="[[layout.slots]]\nname = \"controller\"\nx = \"0 mm\"\ny = \"0 mm\"\nfused = true\n",heads="controller = \"ThermostatHead\"")
const IncubatorModelX = fixture_entry(InstrumentProduct,"IncubatorModelX","""
vendor = "Test"
catalog_number = "X"
product_name = "Incubator model X"
[layout]
[[layout.slots]]
name = "controller"
x = "0 mm"
y = "0 mm"
fused = true
[layout.fixed_heads]
controller = "ThermostatHead"
[layout.source]
$_est
""")
_controller(name,head) = fixture_entry(InstrumentProduct,name,"""
vendor = "Test"
catalog_number = "$name"
product_name = "$name"
[layout]
[[layout.slots]]
name = "controller"
x = "0 mm"
y = "0 mm"
fused = true
[layout.fixed_heads]
controller = "$head"
[layout.source]
$_est
""")
const CapableInstrumentKind = _controller("CapableInstrument","GateHead")
# an instrument with no head performs nothing
const IncapableInstrumentKind = fixture_entry(InstrumentProduct,"IncapableInstrument","""
vendor = "Test"
catalog_number = "IncapableInstrument"
product_name = "IncapableInstrument"
[layout]
[[layout.slots]]
name = "bay"
x = "0 mm"
y = "0 mm"
[layout.source]
$_est
""")

# volumes of the wells used directly by tests
const Well200 = 200u"µL"
const Well80 = 80u"µL"
const Well1000 = 1000u"µL"
const Well10000 = 10000u"µL"
const Well50000 = 50000u"µL"
const Well1000000 = 1000000u"µL"

# Uncommitted location tree built with `build_location` (no database calls, `location_id === nothing`) and plain
# mutating calls. Only the instances referenced by DB-free testsets are built here.
test_lab=build_location("Test Lab")
main_room=build_location("Main Room")
culture_room=build_location("Culture Room")
robot_room=build_location("Robot Room")
incubator1=build_location("Upper Incubator")
incubator2=build_location("Lower Incubator")
shelf1=build_location("Upper Shelf")
shelf2=build_location("Middle Shelf")
shelf3=build_location("Lower Shelf")
hotel1=build_location(THotel,"Hotel 1")
dr1=build_location(TDrawer,"Drawer 1")
dr2=build_location(TDrawer,"Drawer 2")
dr3=build_location(TDrawer,"Drawer 3")
dr4=build_location(TDrawer,"Drawer 4")
l1=build_location(TPlate96,"Left")
l2=build_location(TPlate96,"Left")
l3=build_location(TPlate96,"Left")
l4=build_location(TPlate96,"Left")
r1=build_location(TPlate96,"Right")
r2=build_location(TPlate96,"Right")
r3=build_location(TPlate96,"Right")
r4=build_location(TPlate96,"Right")

plate1=build_location(TPlate96)

set_attribute!(test_lab,Temperature(25u"°C"))
set_attribute!(test_lab,Pressure(1u"atm"))
set_attribute!(hotel1,Temperature(37u"°C"))
set_attribute!(incubator1,Temperature(37u"°C"))

move_into!(test_lab,main_room)
move_into!(test_lab,culture_room)
move_into!(test_lab,robot_room)
move_into!(culture_room,incubator1)
move_into!(culture_room,incubator2)
move_into!(incubator1,shelf1,true)
move_into!(incubator1,shelf2,true)
move_into!(incubator1,shelf3,true)
move_into!(robot_room,hotel1)
move_into!(hotel1,dr1,true;slot="A1")
move_into!(hotel1,dr2,true;slot="B1")
move_into!(hotel1,dr3,true;slot="C1")
move_into!(hotel1,dr4,true;slot="D1")
move_into!(dr1,l1,true;slot="A1")
move_into!(dr1,r1,true;slot="A2")
move_into!(dr2,l2,true;slot="A1")
move_into!(dr2,r2,true;slot="A2")
move_into!(dr3,l3,true;slot="A1")
move_into!(dr3,r3,true;slot="A2")
move_into!(dr4,l4,true;slot="A1")
move_into!(dr4,r4,true;slot="A2")
move_into!(main_room,plate1)

st2 = build_location(TPlate96, "test single namer")
