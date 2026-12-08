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
@reagent water "water" Liquid 18.015u"g/mol" 1.00u"g/mL" 962
@reagent glycerol "glycerol" Liquid missing missing missing
@reagent paba "4-aminobenzoic acid" Solid 137.14u"g/mol" 1.35u"g/mL" 978
@reagent iron_nitrate "Iron Nitrate" Solid 179.86u"g/mol" missing  9815404
@reagent lb "LB Broth" Solid missing missing missing

@attribute TestHumidity u"percent"
@read TestpH nothing
@species TestNa⁺ "TestNa+" 1 22.99u"g/mol"
@species TestCa²⁺ "TestCa2+" 2 40.08u"g/mol"
@species TestH2PO4⁻ "TestH2PO4-" -1 96.99u"g/mol"
@species TestSO4²⁻ "TestSO4 2-" -2 96.06u"g/mol"
@stock test_stock_recipe 1u"mL" * water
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
fixture_entry(Taxon,"Streptococcus_mutans","""
scientific_name = "Streptococcus mutans"
ncbi_taxon_id = 1309
[properties.growth_temperature]
value = "37 °C"
[properties.growth_temperature.source]
$_doc_source
[properties.biosafety_level]
value = 2
[properties.biosafety_level.source]
$_doc_source
""")
fixture_entry(Taxon,"Streptococcus_sanguinis","scientific_name = \"Streptococcus sanguinis\"\n")
fixture_entry(StrainEntry,"SMU_UA159","""
display_name = "Streptococcus mutans UA159"
taxon = "Streptococcus_mutans"
[[alias]]
kind = "ATCC"
value = "ATCC 700610"
""")
fixture_entry(StrainEntry,"SSA_SK36","""
display_name = "Streptococcus sanguinis SK36"
taxon = "Streptococcus_sanguinis"
""")

@attribute Temperature u"°C"
@attribute Pressure u"atm"
@attribute LinearShaking u"Hz"
@attribute Oxygen u"percent"
@attribute Humidity u"percent"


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

for n in ("TSBS","TDrawerSeat","TAltemisBore")
    register!(HoldingInterface(n,"core test interface",missing,missing,(;)))
end

const WP96 = _grid_product(LabwareProduct,"WP96",8,12;capacity="200 µL",interfaces=["TSBS"],body=(127,85))
const WP384 = _grid_product(LabwareProduct,"WP384",16,24;capacity="80 µL",interfaces=["TSBS"],pitch=4.5,body=(127,85))
const Bottle1L = _grid_product(LabwareProduct,"Bottle1L",1,1;capacity="1000 mL")
const IronNitrateBottle = _grid_product(LabwareProduct,"IronNitrateBottle",1,1;capacity="1000 mL")
const LBBottle = _grid_product(LabwareProduct,"LBBottle",1,1;capacity="1000 mL")
const PabaBottle = _grid_product(LabwareProduct,"PabaBottle",1,1;capacity="50 mL")
const AltemisTube = _grid_product(LabwareProduct,"AltemisTube",1,1;capacity="1 mL",interfaces=["TAltemisBore"],body=(6,6))
const AltemisBox = _grid_product(LabwareProduct,"AltemisBox",8,12;accepts=["TAltemisBore"],env=(8,8))
const BioSpaDrawer = _grid_product(LabwareProduct,"BioSpaDrawer",1,2;accepts=["TSBS"],interfaces=["TDrawerSeat"],pitch=130,rotations=[0,180])

# instruments: a head is the controller; an instrument is a product with that head fixed in a slot
const ThermostatHead = _head("ThermostatHead";caps="actuatable_attributes = [\"Temperature\"]")
const GateHead = _head("GateHead";caps="performable_operations = [\"move_into!\",\"transfer!\",\"set_attribute!\",\"record_read!\"]")
const BioSpa = _grid_product(InstrumentProduct,"BioSpa",4,1;fused=false,accepts=["TDrawerSeat"],pitch=300,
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
jensen_lab=build_location("Jensen Lab")
main_room=build_location("Main Room")
culture_room=build_location("Culture Room")
robot_room=build_location("Robot Room")
incubator1=build_location("Upper Incubator")
incubator2=build_location("Lower Incubator")
shelf1=build_location("Upper Shelf")
shelf2=build_location("Middle Shelf")
shelf3=build_location("Lower Shelf")
biospa1=build_location(BioSpa,"Biospa 1")
dr1=build_location(BioSpaDrawer,"Drawer 1")
dr2=build_location(BioSpaDrawer,"Drawer 2")
dr3=build_location(BioSpaDrawer,"Drawer 3")
dr4=build_location(BioSpaDrawer,"Drawer 4")
l1=build_location(WP96,"Left")
l2=build_location(WP96,"Left")
l3=build_location(WP96,"Left")
l4=build_location(WP96,"Left")
r1=build_location(WP96,"Right")
r2=build_location(WP96,"Right")
r3=build_location(WP96,"Right")
r4=build_location(WP96,"Right")

plate1=build_location(WP96)

set_attribute!(jensen_lab,Temperature(25u"°C"))
set_attribute!(jensen_lab,Pressure(1u"atm"))
set_attribute!(biospa1,Temperature(37u"°C"))
set_attribute!(incubator1,Temperature(37u"°C"))

move_into!(jensen_lab,main_room)
move_into!(jensen_lab,culture_room)
move_into!(jensen_lab,robot_room)
move_into!(culture_room,incubator1)
move_into!(culture_room,incubator2)
move_into!(incubator1,shelf1,true)
move_into!(incubator1,shelf2,true)
move_into!(incubator1,shelf3,true)
move_into!(robot_room,biospa1)
move_into!(biospa1,dr1,true;slot="A1")
move_into!(biospa1,dr2,true;slot="B1")
move_into!(biospa1,dr3,true;slot="C1")
move_into!(biospa1,dr4,true;slot="D1")
move_into!(dr1,l1,true;slot="A1")
move_into!(dr1,r1,true;slot="A2")
move_into!(dr2,l2,true;slot="A1")
move_into!(dr2,r2,true;slot="A2")
move_into!(dr3,l3,true;slot="A1")
move_into!(dr3,r3,true;slot="A2")
move_into!(dr4,l4,true;slot="A1")
move_into!(dr4,r4,true;slot="A2")
move_into!(main_room,plate1)

st2 = build_location(WP96, "test single namer")
