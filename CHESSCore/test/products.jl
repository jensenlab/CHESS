# Product entries: labware, heads, instruments and configurations, facets, family builders and the
# compatibility matrix. Fixture data lives in fixtures/products; interfaces and materials in fixtures/registry.
using CHESSCore: Fields, RegistryLoadError, Occupant, Placement, Slot, Single, CellGrid, Stack, Box, Cylinder, RoundedBox,
    Head, Facet, parse_facet, facet, facet_source, facet_keys, heads, CompatibilityMatrix, fit, clears, holds, read_choice, read_string
import CHESSCore

const prod_lib = joinpath(@__DIR__,"fixtures","products")
const reg_lib = joinpath(@__DIR__,"fixtures","registry","library")

for f in readdir(joinpath(reg_lib,"materials");join=true); register!(load_entry(Material,f)); end
for f in readdir(joinpath(reg_lib,"interfaces");join=true); register!(load_entry(HoldingInterface,f)); end
for (n,d) in ("P3Bore15" => "Bore of a rack for 15 mL conical tubes","P3HeadMount" => "Mount for a pipetting head")
    register!(HoldingInterface(n,d,missing,missing,(;)))
end

S(name,x,y;kw...) = Slot(name,(x*u"mm",y*u"mm"),Single();kw...)
product_file(kind,name) = joinpath(prod_lib,kind,name*".toml")
function product_error(E,text;name="entry")
    mktempdir() do dir
        file = joinpath(dir,name*".toml")
        write(file,text)
        try
            load_entry(E,file)
            return nothing
        catch e
            e isa RegistryLoadError || rethrow()
            return sprint(showerror,e)
        end
    end
end
has(s,parts...) = s !== nothing && all(p -> occursin(p,s),parts)
src = "[SRC]\nkind = \"document\"\ndocument = \"d\"\nrevision = \"1\"\n"
grp(name,body) = "[$name]\n$body\n"*replace(src,"[SRC]" => "[$name.source]")

@testset "Products" begin

@testset "Facets" begin
    @test Set(CHESSCore.facet_keys(:labware)) == Set([:optics,:thermal,:gripping,:sealing])
    f = Fields("f.toml",CHESSCore.TOML.parse("wall_colour='black'\nbottom='clear'\nuv_transparent=false\nbottom_thickness='0.19 mm'"))
    o = parse_facet(Optics,f)
    @test o == Optics(:black,:clear,false,0.19u"mm",missing)
    @test parse_facet(Optics,Fields("f.toml",Dict{String,Any}())) == Optics(missing,missing,missing,missing,missing)
    ob = parse_facet(Optics,Fields("f.toml",Dict{String,Any}("bottom"=>"clear","bottom_material"=>"polystyrene")))
    @test ob.bottom_material === lookup_entry(Material,"polystyrene")
    @test parse_facet(Thermal,Fields("f.toml",Dict{String,Any}("wall_thickness"=>"0.3 mm"))) == Thermal(0.3u"mm",missing,missing)
    @test parse_facet(Thermal,Fields("f.toml",Dict{String,Any}("thermal_contact"=>"semi_skirted"))) == Thermal(missing,missing,:semi_skirted)
    @test ismissing(parse_facet(Thermal,Fields("f.toml",Dict{String,Any}("thermal_contact"=>"unknown"))).thermal_contact)
    @test parse_facet(Gripping,Fields("f.toml",Dict{String,Any}("surface"=>"flange","flange_width"=>"2 mm"))) == Gripping(:flange,2.0u"mm",missing)
    @test parse_facet(Gripping,Fields("f.toml",Dict{String,Any}("surface"=>"skirt","skirt_height"=>"6 mm"))) == Gripping(:skirt,missing,6.0u"mm")
    @test parse_facet(Sealing,Fields("f.toml",Dict{String,Any}("lid"=>"snap_cap","seal"=>"none"))) == Sealing(:snap_cap,:none)
    base = "vendor='v'\ncatalog_number='1'\nproduct_name='p'\n"
    e = product_error(LabwareProduct,base*grp("optics","wall_colour = \"purple\""))
    @test has(e,"[optics]","wall_colour","purple","clear, black, white")
    e = product_error(LabwareProduct,base*grp("thermal","wall_thickness = \"-1 mm\"\nbogus = 1"))
    @test has(e,"[thermal]","bogus","unknown field")
    e = product_error(LabwareProduct,base*"[optics]\nwall_colour = \"black\"\n")
    @test has(e,"[optics]","source")                      # a facet is a value group and needs a source
    e = product_error(LabwareProduct,base*grp("optics","bottom_thickness = \"0 mm\""))
    @test has(e,"optics bottom thickness must be positive")
    e = product_error(LabwareProduct,base*grp("thermal","thermal_contact = \"half\""))
    @test has(e,"[thermal]","thermal_contact","half","skirted, semi_skirted, unskirted")
    e = product_error(LabwareProduct,base*grp("optics","bottom_material = \"unobtainium\""))
    @test has(e,"[optics]","bottom_material","unobtainium")
    e = product_error(LabwareProduct,base*grp("gripping","skirt_height = \"0 mm\""))
    @test has(e,"gripping skirt height must be positive")
    e = product_error(LabwareProduct,base*grp("optics","uv_transparent = \"no\""))
    @test has(e,"uv_transparent","true or false")
end

@testset "FacetOwnedByAnotherPackage" begin
    struct P3Magnetic <: Facet
        susceptibility::Union{Missing,Float64}
    end
    CHESSCore.parse_facet(::Type{P3Magnetic},r::Fields) = P3Magnetic(let v = CHESSCore.read_string(r,"susceptibility";required=false); v === missing ? missing : parse(Float64,v) end)
    register_facet!(:labware,:p3_magnetic,P3Magnetic)
    @test :p3_magnetic in CHESSCore.facet_keys(:labware)
    e = product_error(LabwareProduct,"vendor='v'\ncatalog_number='1'\nproduct_name='p'\n"*grp("p3_magnetic","susceptibility = '0.5'"))
    @test e === nothing
    mktempdir() do dir
        write(joinpath(dir,"magnetic.toml"),"vendor='v'\ncatalog_number='1'\nproduct_name='p'\n"*grp("p3_magnetic","susceptibility = '0.5'"))
        p = load_entry(LabwareProduct,joinpath(dir,"magnetic.toml"))
        @test facet(p,:p3_magnetic) == P3Magnetic(0.5) && facet_source(p,:p3_magnetic) isa DocumentSource
        @test ismissing(facet(p,:optics))
        @test content_hash(p) != content_hash(LabwareProduct("magnetic","v","1","p",missing,missing,missing,Slot[],missing,String[],Dict{String,PartMaterial}(),missing,(;),(;)))
    end
end

@testset "LazyAndUnclaimedFacets" begin
    struct P3Lazy <: Facet
        gain::Float64
    end
    CHESSCore.parse_facet(::Type{P3Lazy},r::Fields) = P3Lazy(parse(Float64,CHESSCore.read_string(r,"gain")))
    struct P3Strict <: Facet
        n::Int
    end
    CHESSCore.parse_facet(::Type{P3Strict},r::Fields) = P3Strict(CHESSCore.read_integer(r,"n";required=true))
    head = "vendor='v'\ncatalog_number='1'\nproduct_name='p'\n"
    mktempdir() do dir
        # a table no facet type claims is kept as read, shows up as unclaimed and is part of the hash
        write(joinpath(dir,"lazy_one.toml"),head*grp("p3_lazy","gain = '2.5'"))
        write(joinpath(dir,"lazy_two.toml"),head*grp("p3_lazy","gain = '3.5'"))
        one = load_entry(LabwareProduct,joinpath(dir,"lazy_one.toml"))
        two = load_entry(LabwareProduct,joinpath(dir,"lazy_two.toml"))
        @test one.facets.p3_lazy isa CHESSCore.RawFacet
        @test ismissing(facet(one,:p3_lazy)) && ismissing(CHESSCore.facet_source(one,:p3_lazy))
        @test content_hash(one) != content_hash(two)
        register!(one); register!(two)
        @test ("labware" |> Symbol,"lazy_one",:p3_lazy) in CHESSCore.unclaimed_facets()
        # registering the type with lazy=true parses the loaded tables once and resolves them on use
        register_facet!(:labware,:p3_lazy,P3Lazy;lazy=true)
        @test !(("labware" |> Symbol,"lazy_one",:p3_lazy) in CHESSCore.unclaimed_facets())
        @test facet(one,:p3_lazy) == P3Lazy(2.5)
        @test facet(two,:p3_lazy) == P3Lazy(3.5)
        @test facet_source(one,:p3_lazy) isa DocumentSource
        @test one.facets.p3_lazy isa CHESSCore.RawFacet
        # entries loaded afterwards also keep the table, and the hash does not depend on the file path
        write(joinpath(dir,"lazy_three.toml"),head*grp("p3_lazy","gain = '2.5'"))
        three = load_entry(LabwareProduct,joinpath(dir,"lazy_three.toml"))
        @test three.facets.p3_lazy isa CHESSCore.RawFacet
        @test facet(three,:p3_lazy) == P3Lazy(2.5)
        mktempdir() do other
            write(joinpath(other,"lazy_one.toml"),head*grp("p3_lazy","gain = '2.5'"))
            @test content_hash(load_entry(LabwareProduct,joinpath(other,"lazy_one.toml"))) == content_hash(one)
        end
        # a table that does not fit the type is refused when the entry loads
        write(joinpath(dir,"lazy_bad.toml"),head*grp("p3_lazy","gain = 'x'"))
        @test_throws Exception load_entry(LabwareProduct,joinpath(dir,"lazy_bad.toml"))
        # a table registered lazily for entries already loaded and invalid is refused at registration
        write(joinpath(dir,"lazy_strict.toml"),head*grp("p3_strict","other = 1"))
        register!(load_entry(LabwareProduct,joinpath(dir,"lazy_strict.toml")))
        @test_throws Exception register_facet!(:labware,:p3_strict,P3Strict;lazy=true)
    end
end

@testset "ProductLibrary" begin
    mktempdir() do dir
        lib = joinpath(dir,"lib")
        mkpath(lib)
        for d in ("materials","interfaces"); cp(joinpath(reg_lib,d),joinpath(lib,d)); end
        for d in ("labware","heads","instruments","configurations"); cp(joinpath(prod_lib,d),joinpath(lib,d)); end
        @test load_library(lib) === nothing
    end
    @test lookup_entry(InstrumentConfiguration,"handler_setup").instrument === lookup_entry(InstrumentProduct,"handler")
    @test CHESSCore.registry_directory(InstrumentConfiguration) == "configurations"
    @test CHESSCore.registry_directory(LabwareProduct) == "labware" && CHESSCore.registry_directory(HeadProduct) == "heads"
end

@testset "LabwareProduct" begin
    clear = register!(load_entry(LabwareProduct,product_file("labware","plate96_clear")))
    @test clear.vendor == "Fixture Vendor" && ismissing(clear.manufacturer_number) && clear.notes == "Written out without a family builder"
    @test clear.interfaces == ["SBSFootprint"]
    @test length(clear.slots) == 96 && all(s -> s.fused,clear.slots)
    @test all(s -> s.envelope === missing,clear.slots)       # no well shape, so no envelope
    @test clear.well.capacity == 360.0u"µL" && ismissing(clear.well.shape) && ismissing(clear.well.working_volume)
    @test ismissing(facet(clear,:optics)) && ismissing(clear.sterile) && isempty(clear.materials)
    @test clear.sources.well isa EstimateSource && clear.sources.body isa DocumentSource && keys(clear.sources) == (:body,:layout,:well)
    @test physical(clear).body === clear.body && physical(clear).slots === clear.slots

    black = register!(load_entry(LabwareProduct,product_file("labware","plate96_black")))
    @test black.interfaces == ["SBSFootprint"]               # from the family builder
    @test black.body == RoundedBox(127.76u"mm",85.48u"mm",14.35u"mm";corner_radius=3u"mm")
    @test black.slots[1].name == "A1" && black.slots[1].centre[1] ≈ 14.38 && black.slots[1].centre[2] ≈ 11.24
    @test black.slots[end].name == "H12" && black.slots[end].centre[1] ≈ 14.38+99
    @test black.slots[1].envelope == Cylinder(6.8u"mm",10.7u"mm")   # fused slots take the well shape
    @test black.well.shape == Cylinder(6.8u"mm",10.7u"mm") && black.well.working_volume == 200.0u"µL"
    @test facet(black,:optics) == Optics(:black,:clear,false,0.19u"mm",missing)
    @test facet_source(black,:optics) isa DocumentSource
    @test black.sterile === true && black.sources.supply isa DocumentSource
    @test product_material(black,"body") === lookup_entry(Material,"polystyrene")
    @test ismissing(product_material(black,"lid"))
    @test product_property(black,"body",:max_temperature) == 60.0u"°C"           # product override
    @test product_property_source(black,"body",:max_temperature) isa MeasuredSource
    @test ismissing(product_property(black,"body",:min_temperature))             # polystyrene fixture states none
    @test ismissing(product_property(black,"body",:short_wavelength_cutoff))            # polystyrene fixture states none
    @test ismissing(product_property_source(black,"body",:short_wavelength_cutoff))
    @test ismissing(product_property(black,"lid",:max_temperature))
    @test black.sources.materials.body isa DocumentSource

    # explicit values override the family builder
    over = product_error(LabwareProduct,read(product_file("labware","plate96_black"),String)*"\n[well]\ncapacity = \"1 mL\"\n[well.source]\nkind = \"estimate\"\norigin = \"x\"\n")
    @test has(over,"[well]","not consistent with its shape")

    tube = register!(load_entry(LabwareProduct,product_file("labware","tube15")))
    @test product_property(tube,"body",:short_wavelength_cutoff) == 300.0u"nm" && product_property_source(tube,"body",:short_wavelength_cutoff) isa EstimateSource
    @test tube.body isa CHESSCore.Composite && length(tube.slots) == 1 && tube.slots[1].fused
    @test CHESSCore.shape_height(tube.body) == 120.0u"mm"
    @test tube.well.capacity == 15.0u"mL" && ismissing(tube.well.shape)
    @test tube.interfaces == ["P3Bore15"]
    rack = register!(load_entry(LabwareProduct,product_file("labware","tube_rack")))
    @test length(rack.slots) == 24 && !any(s -> s.fused,rack.slots) && all(s -> s.accepts == ["P3Bore15"],rack.slots)
    @test rack.interfaces == ["SBSFootprint"] && ismissing(rack.well)
    register!(load_entry(LabwareProduct,product_file("labware","tip_rack")))

    # identity: hash covers the physical fields, not the notes; name plus hash
    h = content_hash(clear)
    @test h == content_hash(load_entry(LabwareProduct,product_file("labware","plate96_clear")))
    renoted = LabwareProduct(clear.name,clear.vendor,clear.catalog_number,clear.product_name,clear.manufacturer_number,"other note",
        clear.body,clear.slots,clear.well,clear.interfaces,clear.materials,clear.sterile,clear.facets,clear.sources)
    @test content_hash(renoted) == h
    @test content_hash(black) != content_hash(clear)
    @test entry_identity(black).name == "plate96_black"
    @test lookup_entry(LabwareProduct,"tube15") === tube
    @test_throws UnknownEntryError lookup_entry(LabwareProduct,"nothing_here")
end

@testset "LabwareProductErrors" begin
    base = "vendor='v'\ncatalog_number='1'\nproduct_name='p'\n"
    box = grp("body","[body.shape]\nkind='box'\nlength='127.76 mm'\nwidth='85.48 mm'\nheight='14 mm'")
    @test has(product_error(LabwareProduct,"catalog_number='1'\nproduct_name='p'\n"),"vendor","required")
    @test has(product_error(LabwareProduct,base*"interfaces=['NoSuchInterface']"),"interfaces","NoSuchInterface")
    @test has(product_error(LabwareProduct,base*"typo=1"),"typo","unknown field")
    @test has(product_error(LabwareProduct,base*"[body]\n[body.shape]\nkind='box'\nlength='1 mm'\nwidth='1 mm'\nheight='1 mm'\n"),"[body]","source")
    @test has(product_error(LabwareProduct,base*"[body.source]\nkind='estimate'\norigin='x'\n"),"[body]","no values")
    # a footprint that fails the interface's predicate
    small = grp("body","[body.shape]\nkind='box'\nlength='100 mm'\nwidth='85.48 mm'\nheight='14 mm'")
    @test has(product_error(LabwareProduct,base*"interfaces=['SBSFootprint']\n"*small),"presents interface \"SBSFootprint\"","predicate")
    @test product_error(LabwareProduct,base*"interfaces=['SBSFootprint']\n"*replace(box,"[body]\n" => "[body]\n";count=1)) === nothing
    # wells
    well(body,shape="") = grp("well","capacity = \"360 µL\"\n"*body*shape)
    @test has(product_error(LabwareProduct,base*well("")),"has a well specification but no fused slot")
    fused = grp("layout","[[layout.slots]]\nname='1'\nx='5 mm'\ny='5 mm'\nfused=true")
    @test product_error(LabwareProduct,base*fused*well("")) === nothing
    @test has(product_error(LabwareProduct,base*fused*well("working_volume = \"400 µL\"\n")),"working volume","at most the capacity")
    @test has(product_error(LabwareProduct,base*fused*well("working_volume = \"0 µL\"\n")),"working volume")
    @test has(product_error(LabwareProduct,base*fused*grp("well","capacity='360 mm'")),"capacity","dimension")
    cyl = "[well.shape]\nkind='cylinder'\ndiameter='6.8 mm'\nheight='10.7 mm'\n"
    @test product_error(LabwareProduct,base*fused*grp("well","capacity='360 µL'\n"*cyl)) === nothing        # 389 µL, within 20 %
    e = product_error(LabwareProduct,base*fused*grp("well","capacity='36 µL'\n"*cyl))
    @test has(e,"[well]","capacity 36","not consistent with its shape","check the units")
    e = product_error(LabwareProduct,base*fused*grp("well","capacity='3.6 mL'\n"*cyl))
    @test has(e,"not consistent with its shape")
    boxwell = "[well.shape]\nkind='box'\nlength='9 mm'\nwidth='9 mm'\nheight='10 mm'\n"        # 810 µL: a box is an upper bound
    @test product_error(LabwareProduct,base*fused*grp("well","capacity='360 µL'\n"*boxwell)) === nothing
    @test has(product_error(LabwareProduct,base*fused*grp("well","capacity='1 mL'\n"*boxwell)),"exceeds the volume")
    # materials
    mat(extra="") = grp("materials.body","material = 'polypropylene'\n"*extra)
    @test product_error(LabwareProduct,base*mat()) === nothing
    @test has(product_error(LabwareProduct,base*grp("materials.body","material = 'unobtainium'")),"materials.body","material","unobtainium")
    @test has(product_error(LabwareProduct,base*"[materials.body]\nmaterial='polypropylene'\n"),"[materials.body]","source")
    ov = "[[materials.body.overrides]]\nproperty='max_temperature'\nvalue='60 °C'\n"
    @test has(product_error(LabwareProduct,base*mat(ov)),"overrides[1]","source")             # an override carries its own source
    ovsrc = ov*"[materials.body.overrides.source]\nkind='estimate'\norigin='x'\n"
    @test product_error(LabwareProduct,base*mat(ovsrc)) === nothing
    @test has(product_error(LabwareProduct,base*mat(replace(ovsrc,"max_temperature" => "density"))),"property","density")
    @test has(product_error(LabwareProduct,base*mat(replace(ovsrc,"60 °C" => "60 mm"))),"value","dimension")
    # supply
    @test has(product_error(LabwareProduct,base*grp("supply","sterile = 'yes'")),"sterile","true or false")
    @test has(product_error(LabwareProduct,base*"[supply]\nsterile = true\n"),"[supply]","source")
    # family errors
    @test has(product_error(LabwareProduct,base*"family='sbs_plate'\n"),"family_args","missing parameter")
    @test has(product_error(LabwareProduct,base*"family='nothing'\n"),"unknown family","sbs_plate")
    @test has(product_error(LabwareProduct,base*"family='sbs_plate'\n[family_args]\ndocument='d'\nrevision='1'\nheight=14\ncapacity='360 µL'\n"),"height","quantity string")
    # duplicate slot names
    @test has(product_error(LabwareProduct,base*grp("layout","[[layout.slots]]\nname='a'\nx='1 mm'\ny='1 mm'\n[[layout.slots]]\nname='a'\nx='2 mm'\ny='1 mm'")),"duplicate slot name")
end

@testset "Heads" begin
    h8 = register!(load_entry(HeadProduct,product_file("heads","eight_channel")))
    @test h8 isa Head && h8 isa RegistryEntry
    @test performable_operations(h8) == Set{Function}([transfer!])
    @test isempty(actuatable_attributes(h8)) && isempty(readable_types(h8))
    @test is_capable(h8)
    @test h8.interfaces == ["P3HeadMount"]
    th = register!(load_entry(HeadProduct,product_file("heads","thermostat")))
    @test actuatable_attributes(th) == Set([:Temperature])
    @test performable_operations(th) == Set{Function}([set_attribute!,record_read!])
    @test readable_types(th) == Set([:TestpH])
    @test ismissing(physical(th).body) && isempty(physical(th).slots)
    base = "vendor='v'\ncatalog_number='1'\nproduct_name='p'\n"
    caps(body) = grp("capabilities",body)
    @test has(product_error(HeadProduct,base*caps("performable_operations=['fly!']")),"[capabilities]","performable_operations","fly!")
    @test has(product_error(HeadProduct,base*caps("actuatable_attributes=['Warp']")),"actuatable_attributes","Warp")
    @test has(product_error(HeadProduct,base*caps("readable_types=['nope']")),"readable_types","nope")
    @test has(product_error(HeadProduct,base*"[capabilities]\nperformable_operations=['transfer!']\n"),"[capabilities]","source")
    @test product_error(HeadProduct,base) === nothing                  # a head with no declared capabilities is allowed
    @test isempty(performable_operations(load_entry(HeadProduct,(f = tempname()*".toml"; write(f,base); f))))
    @test has(product_error(HeadProduct,base*"interfaces=['NoSuchInterface']"),"interfaces")
    # another package defines a head type of its own
    struct SchedulerHead <: Head
        name::String
    end
    @test SchedulerHead("g") isa RegistryEntry
end

@testset "Instruments" begin
    handler = register!(load_entry(InstrumentProduct,product_file("instruments","handler")))
    @test [s.name for s in handler.slots] == ["plate_position","tray","mount"]
    @test isempty(handler.fixed_heads) && isempty(heads(handler)) && !is_capable(handler)
    @test isempty(performable_operations(handler))
    @test physical(handler).body isa Box
    freezer = register!(load_entry(InstrumentProduct,product_file("instruments","freezer")))
    @test collect(keys(freezer.fixed_heads)) == ["controller"]
    @test heads(freezer) == [lookup_entry(HeadProduct,"thermostat")]
    @test is_capable(freezer)
    @test actuatable_attributes(freezer) == Set([:Temperature])       # the union over its heads
    @test performable_operations(freezer) == Set{Function}([set_attribute!,record_read!])
    @test readable_types(freezer) == Set([:TestpH])
    base = "vendor='v'\ncatalog_number='1'\nproduct_name='p'\n"
    layout(slots,heads="") = grp("layout",slots*heads)
    s1 = "[[layout.slots]]\nname='head'\nx='0 mm'\ny='0 mm'\nfused=true\n"
    @test has(product_error(InstrumentProduct,base*layout(s1,"[layout.fixed_heads]\nhead='nothing'\n")),"layout.fixed_heads","head","nothing")
    @test has(product_error(InstrumentProduct,base*layout(s1,"[layout.fixed_heads]\nelsewhere='thermostat'\n")),"slot \"elsewhere\"","does not exist")
    open_slot = "[[layout.slots]]\nname='head'\nx='0 mm'\ny='0 mm'\n"
    @test has(product_error(InstrumentProduct,base*layout(open_slot,"[layout.fixed_heads]\nhead='thermostat'\n")),"not a fused mount")
    @test product_error(InstrumentProduct,base*layout(s1,"[layout.fixed_heads]\nhead='thermostat'\n")) === nothing
end

@testset "Configurations" begin
    setup = register!(load_entry(InstrumentConfiguration,product_file("configurations","handler_setup")))
    @test setup.instrument === lookup_entry(InstrumentProduct,"handler")
    @test [(i.slot,i.product.name) for i in setup.installed] == [("plate_position","tip_rack"),("mount","eight_channel")]
    @test setup.installed[1].placement.rotation == 180
    @test heads(setup) == [lookup_entry(HeadProduct,"eight_channel")]
    @test is_capable(setup) && performable_operations(setup) == Set{Function}([transfer!])
    @test physical(setup).slots === setup.instrument.slots
    @test content_hash(setup) == content_hash(load_entry(InstrumentConfiguration,product_file("configurations","handler_setup")))

    cfg(body) = "description = 'd'\ninstrument = 'handler'\n"*body
    inst(slot,kind,name,extra="") = "[[installed]]\nslot = '$slot'\n$kind = '$name'\n$extra"
    # valid variants
    @test product_error(InstrumentConfiguration,cfg(inst("plate_position","labware","plate96_clear","rotation = 180\n"))) === nothing
    @test product_error(InstrumentConfiguration,cfg("")) === nothing
    # the instrument, slot, product must exist
    @test has(product_error(InstrumentConfiguration,"description='d'\ninstrument='nothing'"),"instrument","nothing")
    e = product_error(InstrumentConfiguration,cfg(inst("nowhere","labware","tip_rack")))
    @test has(e,"no such slot","nowhere","plate_position")
    @test has(product_error(InstrumentConfiguration,cfg(inst("tray","labware","nothing"))),"installed[1]","labware")
    @test has(product_error(InstrumentConfiguration,cfg("[[installed]]\nslot='tray'\n")),"exactly one of labware")
    @test has(product_error(InstrumentConfiguration,cfg("[[installed]]\nslot='tray'\nlabware='tip_rack'\nhead='eight_channel'\n")),"exactly one of labware")
    # fixtures must clear: the tip rack is too tall for the tray, a plate is not
    e = product_error(InstrumentConfiguration,cfg(inst("tray","labware","tip_rack")))
    @test has(e,"cannot install \"tip_rack\"","tray","does not clear")
    @test product_error(InstrumentConfiguration,cfg(inst("tray","labware","plate96_clear"))) === nothing
    # holds: a tube is not held by an SBS position
    @test has(product_error(InstrumentConfiguration,cfg(inst("tray","labware","tube15"))),"accepts SBSFootprint","presents P3Bore15")
    # rotation
    @test has(product_error(InstrumentConfiguration,cfg(inst("tray","labware","plate96_clear","rotation = 90\n"))),"does not allow rotation 90")
    @test has(product_error(InstrumentConfiguration,cfg(inst("tray","labware","plate96_clear","rotation = 45\n"))),"rotation")
    @test has(product_error(InstrumentConfiguration,cfg(inst("tray","labware","plate96_clear","anchor = [1]\n"))),"anchor","[row, column]")
    # a head belongs in a mount that accepts it; a labware product does not
    @test product_error(InstrumentConfiguration,cfg(inst("mount","head","eight_channel"))) === nothing
    @test has(product_error(InstrumentConfiguration,cfg(inst("plate_position","head","eight_channel"))),"accepts SBSFootprint","presents P3HeadMount")
    @test has(product_error(InstrumentConfiguration,cfg(inst("mount","labware","plate96_clear"))),"accepts P3HeadMount")
    @test has(product_error(InstrumentConfiguration,cfg(inst("mount","head","thermostat"))),"accepts P3HeadMount")   # presents no mount interface
    # one occupant in a single position
    @test has(product_error(InstrumentConfiguration,cfg(inst("tray","labware","plate96_clear")*inst("tray","labware","plate96_black"))),"more than one product","tray")
    # a fixed head cannot be replaced
    mktempdir() do dir
        write(joinpath(dir,"freezer_setup.toml"),"description='d'\ninstrument='freezer'\n[[installed]]\nslot='controller'\nhead='thermostat'\n")
        err = try load_entry(InstrumentConfiguration,joinpath(dir,"freezer_setup.toml")); nothing catch e e end
        @test err isa RegistryLoadError && has(sprint(showerror,err),"fixed head","thermostat")
    end
end

@testset "InstalledCellsAndStacks" begin
    # a cell-grid block with a stack magazine, built in code
    register!(HoldingInterface("P3Tube","A tube in a block",missing,missing,(;)))
    register!(HoldingInterface("P3Plate","A plate in a magazine",missing,missing,(;)))
    tubeshape = Cylinder(10u"mm",30u"mm")
    block = Slot("block",(50.0,40.0),CellGrid(4,4,12.0,12.0),missing,false,["P3Tube"],[0])
    mag = Slot("magazine",(5.0,5.0),Stack(2),missing,false,["P3Plate"],[0])
    inst = register!(InstrumentProduct("p3_blockdevice","v","1","block device",missing,missing,missing,[block,mag],Dict{String,HeadProduct}(),(;),(;)))
    mktube(n) = LabwareProduct(n,"v","1","tube $n",missing,missing,tubeshape,[S("1",5.0,5.0;fused=true)],missing,["P3Tube"],Dict{String,PartMaterial}(),missing,(;),(;))
    mkplate(n) = LabwareProduct(n,"v","2","plate $n",missing,missing,missing,Slot[],missing,["P3Plate"],Dict{String,PartMaterial}(),missing,(;),(;))
    tubes = [register!(mktube("p3_tube$i")) for i in 1:2]
    plates = [register!(mkplate("p3_plate$i")) for i in 1:3]
    ins(slot,p;kw...) = Installation(slot,p,Placement(;kw...))
    ok(inst_list) = (c = InstrumentConfiguration("p3_cfg","d",inst,inst_list); CHESSCore.validate(c); true)
    @test ok([ins("block",tubes[1];anchor=(1,1)),ins("block",tubes[2];anchor=(1,2))])
    @test_throws ArgumentError ok([ins("block",tubes[1];anchor=(1,1)),ins("block",tubes[2];anchor=(1,1))])     # same cell
    @test_throws ArgumentError ok([ins("block",tubes[1];anchor=(5,1))])                                         # outside the grid
    @test ok([ins("magazine",plates[1];stack_end=:top),ins("magazine",plates[2];stack_end=:bottom)])
    err = try ok([ins("magazine",plates[1]),ins("magazine",plates[2]),ins("magazine",plates[3])]); nothing catch e e end
    @test err isa ArgumentError && occursin("is full",err.msg)
end

@testset "OccupantOfProduct" begin
    black = lookup_entry(LabwareProduct,"plate96_black")
    o = Occupant(black)
    @test (o.rows,o.cols,o.pitch_x,o.pitch_y) == (8,12,9.0,9.0) && o.interfaces == ["SBSFootprint"] && o.shape === black.body
    t = Occupant(lookup_entry(LabwareProduct,"tube15"))
    @test (t.rows,t.cols) == (1,1) && ismissing(t.pitch_x)
    @test (Occupant(lookup_entry(LabwareProduct,"tube_rack")).rows) == 1       # open slots are not wells
    @test Occupant(lookup_entry(HeadProduct,"eight_channel")).interfaces == ["P3HeadMount"]
    # a strip of eight fused slots in a column is an 8 × 1 occupant
    strip = LabwareProduct("p3_strip","v","3","strip",missing,missing,Cylinder(5u"mm",20u"mm"),
        [S("$(CHESSCore.row_letters(r))1",4.5,4.5+9*(r-1);fused=true) for r in 1:8],missing,String[],Dict{String,PartMaterial}(),missing,(;),(;))
    so = Occupant(strip)
    @test (so.rows,so.cols,so.pitch_y) == (8,1,9.0) && ismissing(so.pitch_x)
    ring = LabwareProduct("p3_ring","v","4","ring",missing,missing,missing,[S("1",0.0,0.0;fused=true),S("2",5.0,3.0;fused=true),S("3",1.0,9.0;fused=true)],
        missing,String[],Dict{String,PartMaterial}(),missing,(;),(;))
    @test (Occupant(ring).rows,Occupant(ring).cols) == (1,1)                    # irregular layouts are one cell
end

@testset "CompatibilityMatrix" begin
    handler = lookup_entry(InstrumentProduct,"handler")
    m = compatibility_matrix(handler)
    @test m isa CompatibilityMatrix && m.owner == "handler"
    row(slot,product) = only(r for r in m.rows if r.slot == slot && r.product == product)
    @test row("plate_position","plate96_clear").verdict == :accepted
    @test row("plate_position","plate96_clear").rotations == [0,180]
    @test row("plate_position","tip_rack").verdict == :accepted
    @test row("tray","plate96_clear").rotations == [0]
    @test row("tray","tip_rack").verdict == :fails_geometry                 # held, but too tall
    @test row("tray","tip_rack").clears === false && row("tray","tip_rack").holds
    @test occursin("does not clear",join(row("tray","tip_rack").reasons))
    @test row("mount","eight_channel").verdict == :accepted
    @test !any(r -> r.slot == "mount" && r.product == "plate96_clear",m.rows)   # not held: left out
    @test !any(r -> r.product == "tube15",m.rows)
    full = compatibility_matrix(handler;include_unheld=true)
    @test only(r for r in full.rows if r.slot == "mount" && r.product == "tube15").verdict == :not_held
    # a slot with no envelope: the declared rule decides and the verdict says the geometry is unknown
    bare = InstrumentProduct("p3_bare","v","9","bare",missing,missing,missing,[S("pos",0.0,0.0;accepts=["SBSFootprint"])],Dict{String,HeadProduct}(),(;),(;))
    r = @test_logs (:warn,r"Unknown geometry") match_mode=:any only(compatibility_matrix(bare;candidates=[lookup_entry(LabwareProduct,"plate96_clear")]).rows)
    @test r.verdict == :accepted_unknown_geometry && ismissing(r.clears)
    # the warning can be turned off for a block; the verdict is the same
    quiet = @test_logs min_level=Base.CoreLogging.Debug only(CHESSCore.without_geometry_warnings(() -> compatibility_matrix(bare;candidates=[lookup_entry(LabwareProduct,"plate96_clear")]).rows))
    @test quiet.verdict == :accepted_unknown_geometry
    # a rack against the matrix: tubes are held by the bores, a plate is not
    rack = lookup_entry(LabwareProduct,"tube_rack")
    rm = compatibility_matrix(rack)
    @test length(rm.rows) == 24 && all(r -> r.product == "tube15" && r.verdict in (:accepted,:accepted_unknown_geometry),rm.rows)
    # a deep container does not clear a shallow bore
    deep = LabwareProduct("p3_longtube","v","5","long tube",missing,missing,Cylinder(17u"mm",150u"mm"),[S("1",8.5,8.5;fused=true)],
        missing,["P3Bore15"],Dict{String,PartMaterial}(),missing,(;),(;))
    dm = compatibility_matrix(rack;candidates=[deep])
    @test all(r -> r.verdict == :fails_geometry,dm.rows) && !isempty(dm.rows)
    # printable
    text = sprint(show,MIME("text/plain"),m)
    @test occursin("Compatibility of handler",text) && occursin("Slot tray",text) && occursin("tip_rack",text) && occursin("fails geometry",text)
    @test occursin("rotations 0, 180",text)
    @test sprint(show,m) == "CompatibilityMatrix(handler, $(length(m.rows)) rows)"
    @test occursin("Slot plate_position",sprint(print_compatibility,handler))
    @test occursin("no open slot",sprint(show,MIME("text/plain"),compatibility_matrix(lookup_entry(LabwareProduct,"plate96_clear"))))
end

end
