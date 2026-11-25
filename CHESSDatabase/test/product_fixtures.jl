# Test products: instruments with a controller head, and small labware for slot and placement tests.
# Registrations throw when a name is registered twice, so each product is declared once per test process.
using CHESSCore, Unitful

function test_fixture_entry(E,name,text)
    mktempdir() do dir
        file=joinpath(dir,name*".toml")
        write(file,text)
        return register!(load_entry(E,file))
    end
end

const _fixture_estimate="kind = \"estimate\"\norigin = \"CHESSDatabase test fixture\"\n"

# A labware product with a fused `rows` x `cols` grid of wells of `capacity` (a string such as "200 µL").
function test_grid_labware(name,rows,cols,capacity)
    test_fixture_entry(LabwareProduct,name,"""
vendor = "Test"
catalog_number = "$name"
product_name = "$name"
[body]
[body.shape]
kind = "box"
length = "127 mm"
width = "85 mm"
height = "14 mm"
[body.source]
$_fixture_estimate
[layout]
[[layout.slots]]
builder = "grid"
origin_x = "10 mm"
origin_y = "10 mm"
pitch_x = "9 mm"
pitch_y = "9 mm"
rows = $rows
cols = $cols
fused = true
[layout.source]
$_fixture_estimate
[well]
capacity = "$capacity"
[well.source]
$_fixture_estimate
""")
end

# An instrument whose controller head performs `operations` and reads `reads`. With no head name it has no head, so it
# performs nothing.
function test_instrument(name,head_name=nothing;operations=String[],reads=String[])
    fixed=""
    if !isnothing(head_name)
        test_fixture_entry(HeadProduct,head_name,"""
vendor = "Test"
catalog_number = "$head_name"
product_name = "$head_name"
[capabilities]
performable_operations = [$(join(repr.(operations),","))]
readable_types = [$(join(repr.(reads),","))]
[capabilities.source]
$_fixture_estimate
""")
        fixed="[layout.fixed_heads]\ncontroller = \"$head_name\"\n"
    end
    test_fixture_entry(InstrumentProduct,name,"""
vendor = "Test"
catalog_number = "$name"
product_name = "$name"
[layout]
[[layout.slots]]
name = "controller"
x = "0 mm"
y = "0 mm"
fused = true
$fixed[layout.source]
$_fixture_estimate
""")
end

# Interfaces and products for the placement tests: a tube (one fused well), a plate (open stack slot of three, reached at
# both ends), a block (a 2 x 3 cell grid for tubes that takes quarter turns of 0 and 180 degrees) and a rack (two open single slots).
for n in ("DbTestTube","DbTestPlate")
    register!(HoldingInterface(n,"CHESSDatabase test interface",missing,missing,(;)))
end

const DbTestTube=test_fixture_entry(LabwareProduct,"DbTestTube","""
vendor = "Test"
catalog_number = "DbTestTube"
product_name = "DbTestTube"
interfaces = ["DbTestTube"]
[body]
[body.shape]
kind = "box"
length = "10 mm"
width = "10 mm"
height = "40 mm"
[body.source]
$_fixture_estimate
[layout]
[[layout.slots]]
name = "1"
x = "5 mm"
y = "5 mm"
fused = true
[layout.source]
$_fixture_estimate
[well]
capacity = "1 mL"
[well.source]
$_fixture_estimate
""")

const DbTestPlate=test_fixture_entry(LabwareProduct,"DbTestPlate","""
vendor = "Test"
catalog_number = "DbTestPlate"
product_name = "DbTestPlate"
interfaces = ["DbTestPlate"]
[body]
[body.shape]
kind = "box"
length = "50 mm"
width = "50 mm"
height = "14 mm"
[body.source]
$_fixture_estimate
[layout]
[[layout.slots]]
name = "A1"
x = "10 mm"
y = "10 mm"
fused = true
[layout.source]
$_fixture_estimate
[well]
capacity = "200 µL"
[well.source]
$_fixture_estimate
""")

const DbTestMagazine=test_fixture_entry(LabwareProduct,"DbTestMagazine","""
vendor = "Test"
catalog_number = "DbTestMagazine"
product_name = "DbTestMagazine"
[body]
[body.shape]
kind = "box"
length = "100 mm"
width = "100 mm"
height = "100 mm"
[body.source]
$_fixture_estimate
[layout]
[[layout.slots]]
name = "stack"
x = "0 mm"
y = "0 mm"
form = "stack"
capacity = 3
ends = ["top", "bottom"]
accepts = ["DbTestPlate"]
[layout.source]
$_fixture_estimate
""")

const DbTestBlock=test_fixture_entry(LabwareProduct,"DbTestBlock","""
vendor = "Test"
catalog_number = "DbTestBlock"
product_name = "DbTestBlock"
[body]
[body.shape]
kind = "box"
length = "100 mm"
width = "100 mm"
height = "30 mm"
[body.source]
$_fixture_estimate
[layout]
[[layout.slots]]
name = "block"
x = "10 mm"
y = "10 mm"
form = "cell_grid"
rows = 2
cols = 3
pitch_x = "12 mm"
pitch_y = "12 mm"
rotations = [0, 180]
accepts = ["DbTestTube"]
[layout.source]
$_fixture_estimate
""")

const DbTestRack=test_fixture_entry(LabwareProduct,"DbTestRack","""
vendor = "Test"
catalog_number = "DbTestRack"
product_name = "DbTestRack"
[body]
[body.shape]
kind = "box"
length = "100 mm"
width = "40 mm"
height = "30 mm"
[body.source]
$_fixture_estimate
[layout]
[[layout.slots]]
builder = "grid"
origin_x = "10 mm"
origin_y = "10 mm"
pitch_x = "20 mm"
pitch_y = "20 mm"
rows = 1
cols = 2
accepts = ["DbTestTube"]
[layout.source]
$_fixture_estimate
""")
