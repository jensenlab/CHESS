# Test products for the protocol tests: well grids (fused wells), a head-less space and a reader instrument.
# Products are registered from TOML text, so each is declared once per test process.
using CHESSCore, Unitful

function protocol_fixture_entry(E, name, text)
    mktempdir() do dir
        file = joinpath(dir, name * ".toml")
        write(file, text)
        return register!(load_entry(E, file))
    end
end

# The holding interface the test plates present and the reader's bay accepts.
register!(HoldingInterface("ProtocolTestSBS", "CHESSProtocols test interface", missing, missing, (;)))

const _fixture_estimate = "kind = \"estimate\"\norigin = \"CHESSProtocols test fixture\"\n"

# A labware product with a fused `rows` x `cols` grid of wells of `capacity` (a string such as "2000 µL"). It
# presents the test holding interface when `interface` is true.
function protocol_grid_labware(name, rows, cols, capacity; interface = false)
    ifc = interface ? "interfaces = [\"ProtocolTestSBS\"]\n" : ""
    protocol_fixture_entry(LabwareProduct, name, """
vendor = "Test"
catalog_number = "$name"
product_name = "$name"
$ifc[body]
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

# An instrument whose controller head performs `operations` and reads `reads`, with a bay that holds one plate.
function protocol_reader_instrument(name, head_name; operations, reads)
    protocol_fixture_entry(HeadProduct, head_name, """
vendor = "Test"
catalog_number = "$head_name"
product_name = "$head_name"
[capabilities]
performable_operations = [$(join(repr.(operations), ","))]
readable_types = [$(join(repr.(reads), ","))]
[capabilities.source]
$_fixture_estimate
""")
    protocol_fixture_entry(InstrumentProduct, name, """
vendor = "Test"
catalog_number = "$name"
product_name = "$name"
[layout]
[[layout.slots]]
name = "controller"
x = "0 mm"
y = "0 mm"
fused = true
[[layout.slots]]
name = "bay"
x = "0 mm"
y = "20 mm"
accepts = ["ProtocolTestSBS"]
[layout.slots.envelope]
kind = "box"
length = "140 mm"
width = "95 mm"
height = "40 mm"
[layout.fixed_heads]
controller = "$head_name"
[layout.source]
$_fixture_estimate
""")
end
