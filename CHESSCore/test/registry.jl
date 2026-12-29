using CHESSCore, Test, Unitful, Dates
using CHESSCore: Fields, read_string, read_quantity, read_group, read_reference, fail

# A registry defined outside CHESSCore, as another package would define one.
module WidgetRegistry
using CHESSCore, Unitful
using CHESSCore: Fields, read_string, read_quantity, read_group, read_reference
struct Widget <: RegistryEntry
    name::String
    description::String
    height::Union{Missing,Unitful.Length}
    material::Material
    colour::Union{Missing,String}
    sources::NamedTuple
end
CHESSCore.registry_name(::Type{Widget}) = :widgets
function CHESSCore.parse_entry(::Type{Widget},name,r::Fields)
    colour = missing
    sources = (;)
    group = read_group(r,"colour_group")
    if group !== missing
        colour = read_string(group.fields,"colour")
        sources = (colour = group.source,)
    end
    Widget(name,read_string(r,"description"),read_quantity(r,"height",u"m"),read_reference(r,"material",Material),colour,sources)
end
CHESSCore.identity_fields(::Type{Widget}) = (:description,:height,:material,:colour,:sources)
function CHESSCore.validate(w::Widget)
    ismissing(w.height) || w.height > 0u"m" || throw(ArgumentError("widget height must be positive"))
end
end
using .WidgetRegistry: Widget

fixture_library = joinpath(@__DIR__,"fixtures","registry","library")

# The text of the error raised by loading `text` as an entry named `name`.
function load_error(E,text;name="entry",setup=nothing)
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

@testset "Registry" begin

@testset "SourcesAndQuantities" begin
    @test CHESSCore.parse_quantity("127.76 mm") == 127.76u"mm"
    @test CHESSCore.parse_quantity("-20 °C") == -20.0u"°C"
    @test CHESSCore.parse_quantity("1e-3 L") == 1.0e-3u"L"
    @test_throws ArgumentError CHESSCore.parse_quantity("127.76")
    @test_throws ArgumentError CHESSCore.parse_quantity("127.76 furlongs")
    @test_throws ArgumentError CHESSCore.parse_quantity("mm")
end

@testset "ContentHash" begin
    m(; kw...) = Material("test_hash","d",kw[:max],missing,missing,(temperature = DocumentSource("doc","A"),))
    a = m(max = 121.0u"°C")
    @test content_hash(a) == content_hash(m(max = 394.15u"K"))        # unit normalization
    @test content_hash(a) == content_hash(m(max = 121.00000000000001u"°C")) # rounding noise
    @test content_hash(a) != content_hash(m(max = 120.0u"°C"))
    @test length(content_hash(a)) == 64
    @test entry_identity(a) == (name = "test_hash", hash = content_hash(a))
    # name is not part of the hash; description and source are
    renamed = Material("other","d",121.0u"°C",missing,missing,(temperature = DocumentSource("doc","A"),))
    @test content_hash(renamed) == content_hash(a)
    @test content_hash(Material("test_hash","d2",121.0u"°C",missing,missing,(temperature = DocumentSource("doc","A"),))) != content_hash(a)
    @test content_hash(Material("test_hash","d",121.0u"°C",missing,missing,(temperature = DocumentSource("doc","B"),))) != content_hash(a)
    # pinned value: guards the canonical text format against accidental change
    @test CHESSCore.canonical(a) == "Material(description=\"d\",max_temperature=q(394.15 K),min_temperature=missing,name=\"test_hash\",short_wavelength_cutoff=missing,sources=(temperature=DocumentSource(document=\"doc\",revision=\"A\")))"
    @test content_hash(a) == "30c53fd52888e9476e98a508b903178614112707d30c3bba7c4fd7bbf1f7031d"
    # dictionaries and named tuples do not depend on insertion order
    @test CHESSCore.canonical(Dict("a"=>1,"b"=>2)) == CHESSCore.canonical(Dict("b"=>2,"a"=>1))
    @test CHESSCore.canonical((a=1,b=2)) == CHESSCore.canonical((b=2,a=1))
    @test CHESSCore.canonical(12.776u"cm") == CHESSCore.canonical(127.76u"mm")
    @test CHESSCore.canonical(0.0) == CHESSCore.canonical(-0.0)
end

@testset "RegistryContract" begin
    @test registry(Material) isa Registry
    @test registry(:materials) === registry(Material)
    @test_throws ArgumentError registry(:no_such_registry)
    @test define_registry!(Material) === registry(Material) # idempotent
    mat = Material("contract_mat","d",100.0u"°C",missing,missing,(temperature = EstimateSource("test"),))
    @test register!(mat) === mat
    @test lookup_entry(Material,"contract_mat") === mat
    @test register!(Material("contract_mat","d",100.0u"°C",missing,missing,(temperature = EstimateSource("test"),))) === mat # same content
    err = try register!(Material("contract_mat","d",101.0u"°C",missing,missing,(temperature = EstimateSource("test"),))); nothing catch e e end
    @test err isa DuplicateEntryError
    @test occursin("never edited in place",sprint(showerror,err))
    err = try lookup_entry(Material,"nope"); nothing catch e e end
    @test err isa UnknownEntryError
    @test occursin("contract_mat",sprint(showerror,err))
    @test "contract_mat" in [e.name for e in entries(Material)]
    # an invalid entry is refused at registration
    bad = Material("contract_bad","d",10.0u"°C",missing,missing,(temperature = EstimateSource("test"),))
    @test_throws ArgumentError register!(Material("contract_bad","d",10.0u"°C",20.0u"°C",missing,(temperature = EstimateSource("test"),)))
    @test !haskey(registry(Material).entries,"contract_bad")
end

@testset "LoadFixtures" begin
    pp = load_entry(Material,joinpath(fixture_library,"materials","polypropylene.toml"))
    @test pp.name == "polypropylene"
    @test max_temperature(pp) == 121.0u"°C"
    @test min_temperature(pp) == -20.0u"°C"
    @test short_wavelength_cutoff(pp) == 300.0u"nm"
    @test pp.sources.temperature == DocumentSource("Fixture material data sheet","B")
    @test pp.sources.optics isa EstimateSource
    ps = load_entry(Material,joinpath(fixture_library,"materials","polystyrene.toml"))
    @test max_temperature(ps) == 70.0u"°C"
    @test ismissing(min_temperature(ps)) && ismissing(short_wavelength_cutoff(ps))
    @test ps.sources.temperature == MeasuredSource("Fixture Lab",Date(2025,3,1))
    @test !haskey(ps.sources,:optics)
    glass = load_entry(Material,joinpath(fixture_library,"materials","borosilicate_glass.toml"))
    @test ismissing(max_temperature(glass)) && glass.sources == (;)
    # loading is repeatable and does not register
    @test content_hash(pp) == content_hash(load_entry(Material,joinpath(fixture_library,"materials","polypropylene.toml")))
    @test !haskey(registry(Material).entries,"polypropylene")
end

@testset "LoadErrors" begin
    contains(s,parts...) = s !== nothing && all(p -> occursin(p,s),parts)
    good_source = "[temperature.source]\nkind = \"estimate\"\norigin = \"x\"\n"
    @test contains(load_error(Material,"description = \"d\"\n[temperature]\nmax = \"100 °C\"\n"),
        "entry.toml","[temperature]","source","no source")
    @test contains(load_error(Material,"description = \"d\"\n[temperature]\n"*good_source),
        "[temperature]","no values")
    @test contains(load_error(Material,"description = \"d\"\n[temperature]\nmax = \"100 mm\"\n"*good_source),
        "[temperature]","max","dimension")
    @test contains(load_error(Material,"description = \"d\"\n[temperature]\nmax = 100\n"*good_source),
        "[temperature]","max","quantity string")
    @test contains(load_error(Material,"description = \"d\"\n[temperature]\nmax = \"100\"\n"*good_source),
        "max","not a quantity")
    @test contains(load_error(Material,"description = \"d\"\n[temperature]\nmax = \"100 flurbs\"\n"*good_source),
        "max","unknown unit")
    @test contains(load_error(Material,"description = \"d\"\n[temperature]\nmaxx = \"100 °C\"\n"*good_source),
        "[temperature]","maxx","unknown field")
    @test contains(load_error(Material,"description = \"d\"\nbogus = 1\n"),"bogus","unknown field")
    @test contains(load_error(Material,"[temperature]\nmax = \"100 °C\"\n"*good_source),"description","required")
    @test contains(load_error(Material,"description = \"d\"\n[temperature]\nmax = \"100 °C\"\n[temperature.source]\nkind = \"guess\"\n"),
        "[temperature.source]","kind","unknown source kind")
    @test contains(load_error(Material,"description = \"d\"\n[temperature]\nmax = \"100 °C\"\n[temperature.source]\nkind = \"document\"\ndocument = \"x\"\n"),
        "[temperature.source]","revision","required")
    @test contains(load_error(Material,"description = \"d\"\n[temperature]\nmax = \"100 °C\"\n[temperature.source]\nkind = \"measured\"\nby = \"me\"\ndate = \"yesterday\"\n"),
        "date","TOML date")
    @test contains(load_error(Material,"description = \"d\"\n[temperature]\nmax = \"10 °C\"\nmin = \"20 °C\"\n"*good_source),
        "entry.toml","must exceed")
    @test contains(load_error(Material,"description = \"d\nbroken"),"entry.toml","invalid TOML")
    @test contains(load_error(Material,"name = \"other\"\ndescription = \"d\"\n"),"name","file name")
    @test contains(load_error(Material,"description = 5\n"),"description","must be a string")
    @test contains(load_error(Material,"description = \"\"\n"),"description","empty")
    @test contains(load_error(Material,"description = \"d\"\ntemperature = 5\n"),"temperature","must be a table")
    # a missing file names the file
    err = try load_entry(Material,"/nonexistent/dir/x.toml"); nothing catch e sprint(showerror,e) end
    @test contains(err,"/nonexistent/dir/x.toml","cannot read")
end

@testset "InterfacesRegistry" begin
    sbs = load_entry(HoldingInterface,joinpath(fixture_library,"interfaces","SBSFootprint.toml"))
    @test sbs.predicate == :footprint
    @test sbs.sources.predicate isa DocumentSource
    @test check_interface(sbs,(length = 127.76u"mm", width = 85.48u"mm")) === true
    @test check_interface(sbs,(length = 85.4u"mm", width = 127.9u"mm")) === false # tolerance applies per side as given
    @test check_interface(sbs,Dict(:length => 127.9u"mm", :width => 85.3u"mm")) === true
    @test check_interface(sbs,(length = 120.0u"mm", width = 85.48u"mm")) === false
    @test ismissing(check_interface(sbs,(length = 127.76u"mm",)))   # unknown facts: unknown, not false
    tips = load_entry(HoldingInterface,joinpath(fixture_library,"interfaces","TipReservoir.toml"))
    @test ismissing(tips.predicate)
    @test ismissing(check_interface(tips,(length = 1u"mm",)))
    contains(s,parts...) = s !== nothing && all(p -> occursin(p,s),parts)
    @test contains(load_error(HoldingInterface,""),"description","required")
    @test contains(load_error(HoldingInterface,"description = \"\"\n"),"description","empty")
    @test contains(load_error(HoldingInterface,"description = \"d\"\n[predicate]\nkind = \"footprint\"\nlength = \"1 mm\"\nwidth = \"1 mm\"\ntolerance = \"1 mm\"\n"),
        "[predicate]","no source")
    src = "[predicate.source]\nkind = \"estimate\"\norigin = \"x\"\n"
    @test contains(load_error(HoldingInterface,"description = \"d\"\n[predicate]\nkind = \"nonesuch\"\n"*src),"[predicate]","kind","unknown predicate","footprint")
    @test contains(load_error(HoldingInterface,"description = \"d\"\n[predicate]\nkind = \"footprint\"\nlength = \"1 mm\"\nwidth = \"1 mm\"\n"*src),"[predicate]","tolerance","required")
    @test contains(load_error(HoldingInterface,"description = \"d\"\n[predicate]\nkind = \"footprint\"\nlength = \"1 mm\"\nwidth = \"1 mm\"\ntolerance = \"1 mm\"\nextra = \"1 mm\"\n"*src),"extra","unknown field")
    # undeclared interface use is an error
    register!(sbs)
    @test require_interfaces(["SBSFootprint"]) == [sbs]
    err = try require_interfaces(["SBSFootprint","NoSuchInterface"]); nothing catch e e end
    @test err isa UnknownEntryError
    @test occursin("NoSuchInterface",sprint(showerror,err))
    # custom predicate
    register_predicate!(:at_most_height,r -> (limit = read_quantity(r,"limit",u"mm";required=true),),
        (p,facts) -> ismissing(get(facts,:height,missing)) ? missing : facts.height <= p.limit)
    h = HoldingInterface("LowProfile","d",:at_most_height,(limit = 20.0u"mm",),(predicate = EstimateSource("x"),))
    @test check_interface(h,(height = 10u"mm",)) === true
    @test check_interface(h,(height = 30u"mm",)) === false
end

@testset "MaterialOverrides" begin
    pp = load_entry(Material,joinpath(fixture_library,"materials","polypropylene.toml"))
    @test material_property(pp,:max_temperature) == 121.0u"°C"
    @test property_source(pp,:max_temperature) isa DocumentSource
    over = PropertyOverride(:max_temperature,60.0u"°C",MeasuredSource("Fixture Lab",Date(2025,5,2)))
    @test material_property(pp,:max_temperature,(over,)) == 60.0u"°C"
    @test property_source(pp,:max_temperature,(over,)) isa MeasuredSource
    @test material_property(pp,:min_temperature,(over,)) == -20.0u"°C" # other properties still come from the material
    glass = load_entry(Material,joinpath(fixture_library,"materials","borosilicate_glass.toml"))
    @test ismissing(material_property(glass,:max_temperature))
    @test ismissing(property_source(glass,:max_temperature))
    @test material_property(glass,:max_temperature,(over,)) == 60.0u"°C"
    @test_throws ArgumentError PropertyOverride(:density,1.0u"g/mL",EstimateSource("x"))
    @test_throws ArgumentError material_property(pp,:density)
end

@testset "FamiliesAndOpenRegistries" begin
    define_registry!(Widget)
    @test registry(Widget).name == :widgets
    register!(load_entry(Material,joinpath(fixture_library,"materials","polystyrene.toml")))
    register_family!(:widgets,"round",args -> Dict{String,Any}(
        "description" => "round widget of diameter $(args["diameter"])",
        "height" => "5 cm",
        "material" => "polystyrene",
        "colour_group" => Dict{String,Any}("colour" => "grey","source" => Dict{String,Any}("kind"=>"estimate","origin"=>"family default"))))
    @test family_names(:widgets) == ["round"]
    blue = load_entry(Widget,joinpath(fixture_library,"widgets","blue.toml"))
    @test blue.description == "round widget of diameter 10 mm"      # from the builder
    @test blue.height == 5.0u"cm"                                     # from the builder
    @test blue.colour == "blue"                                       # explicit value overrides the builder's
    @test blue.sources.colour == EstimateSource("fixture")            # nested tables merge key by key
    @test blue.material === lookup_entry(Material,"polystyrene")
    plain = load_entry(Widget,joinpath(fixture_library,"widgets","plain.toml"))
    @test plain.height == 3.0u"cm"
    @test content_hash(blue) != content_hash(plain)
    contains(s,parts...) = s !== nothing && all(p -> occursin(p,s),parts)
    @test contains(load_error(Widget,"family = \"nonesuch\"\n"),"family","unknown family","round")
    @test contains(load_error(Widget,"family = \"round\"\n"),"family_args","rejected","diameter")
    @test contains(load_error(Widget,"family_args = {}\n"),"family_args","without a family")
    @test contains(load_error(Widget,"family = \"round\"\nfamily_args = 5\n"),"family_args","table")
    @test contains(load_error(Widget,"family = \"round\"\nmaterial = \"unobtainium\"\n[family_args]\ndiameter = \"1 mm\"\n"),
        "material","unobtainium","polystyrene")
    @test contains(load_error(Widget,"description = \"d\"\nheight = \"-1 cm\"\nmaterial = \"polystyrene\"\n"),"must be positive")
    @test contains(load_error(Widget,"description = \"d\"\nheight = \"1 cm\"\nmaterial = \"unobtainium\"\n"),"material","no materials entry")
    # a different type may not take over a registry name
    struct ImpostorWidget <: RegistryEntry; name::String; end
    CHESSCore.registry_name(::Type{ImpostorWidget}) = :widgets
    @test_throws ArgumentError define_registry!(ImpostorWidget)
end

@testset "LibraryAndRegisterLab" begin
    mktempdir() do dir
        cp(fixture_library,joinpath(dir,"lib"))
        module_src = """
        module FixtureLabLibrary
        using CHESSCore, Unitful
        CHESSCore.@library_data "lib"
        end
        """
        file = joinpath(dir,"FixtureLabLibrary.jl")
        write(file,module_src)
        lab = include(file)
        @test only(Base.invokelatest(CHESSCore._library_dirs,lab)) == joinpath(dir,"lib")
        Base.invokelatest(CHESSCore.register_lab,lab)
        @test lookup_entry(Material,"polypropylene").max_temperature == 121.0u"°C"
        @test lookup_entry(HoldingInterface,"TipReservoir") isa HoldingInterface
        @test lookup_entry(Widget,"blue").colour == "blue"
        # loading the same library again is a no-op
        Base.invokelatest(CHESSCore.register_lab,lab)
        @test count(e -> e.name == "polypropylene",entries(Material)) == 1
        # a registry defined after the lab registered loads from the registered libraries on request
        delete!(registry(Widget).entries,"blue"); delete!(registry(Widget).definitions,"blue")
        @test_throws UnknownEntryError lookup_entry(Widget,"blue")
        @test load_registered_libraries(Widget) === nothing
        @test lookup_entry(Widget,"blue").colour == "blue"
        @test load_registered_libraries(Widget) === nothing
        @test count(e -> e.name == "blue",entries(Widget)) == 1
        # the macro declares the directory and every file in it as precompile dependencies
        ex = macroexpand(@__MODULE__,:(CHESSCore.@library_data "fixtures/registry/library"))
        deps = [a.args[2] for a in filter(a -> a isa Expr && a.head === :call && a.args[1] == :(Base.include_dependency),ex.args)]
        @test any(endswith("polypropylene.toml"),deps)
        @test any(endswith("library"),deps)
        @test_throws ArgumentError macroexpand(@__MODULE__,:(CHESSCore.@library_data "fixtures/registry/no_such_dir"))
    end
    # two libraries that define one name differently load side by side, as library/name
    mktempdir() do dir
        mkpath(joinpath(dir,"materials"))
        write(joinpath(dir,"materials","sbs_mat.toml"),"description = \"first\"\n")
        load_library(dir;library="sbs_first")
        @test lookup_entry(Material,"sbs_mat").description == "first"
        mktempdir() do dir2
            mkpath(joinpath(dir2,"materials"))
            write(joinpath(dir2,"materials","sbs_mat.toml"),"description = \"changed\"\n")
            load_library(dir2;library="sbs_second")
        end
        @test lookup_entry(Material,"sbs_first/sbs_mat").description == "first"
        @test lookup_entry(Material,"sbs_second/sbs_mat").description == "changed"
        err = try lookup_entry(Material,"sbs_mat"); nothing catch e e end
        @test err isa AmbiguousEntryError
        @test occursin("sbs_second/sbs_mat",sprint(showerror,err))
        @test has_entry(Material,"sbs_mat")
        @test entry_origins(Material,"sbs_mat") == ["sbs_first","sbs_second"]
        @test entry_origins(Material,"sbs_second/sbs_mat") == ["sbs_second"]
        @test_throws UnknownEntryError lookup_entry(Material,"nolib/sbs_mat")
        # a library that defines the same as one of them joins it
        mktempdir() do dir3
            mkpath(joinpath(dir3,"materials"))
            write(joinpath(dir3,"materials","sbs_mat.toml"),"description = \"changed\"\n")
            load_library(dir3;library="sbs_third")
        end
        @test entry_origins(Material,"sbs_second/sbs_mat") == ["sbs_second","sbs_third"]
        @test lookup_entry(Material,"sbs_third/sbs_mat") === lookup_entry(Material,"sbs_second/sbs_mat")
        # two definitions within one library are still an error
        register!(Material("dup_in_library","other",100.0u"°C",missing,missing,(temperature = EstimateSource("test"),)))
        @test_throws DuplicateEntryError register!(Material("dup_in_library","another",100.0u"°C",missing,missing,(temperature = EstimateSource("test"),)))
    end
    # errors in a library name the file
    mktempdir() do dir
        mkpath(joinpath(dir,"materials"))
        write(joinpath(dir,"materials","broken.toml"),"description = \"d\"\n[temperature]\nmax = \"1 °C\"\n")
        err = try load_library(dir); nothing catch e e end
        @test err isa RegistryLoadError
        @test occursin(joinpath(dir,"materials","broken.toml"),sprint(showerror,err))
        # directories for registries that are not defined are skipped
        rm(joinpath(dir,"materials","broken.toml"))
        mkpath(joinpath(dir,"undefined_registry"))
        write(joinpath(dir,"undefined_registry","x.toml"),"anything = 1\n")
        @test load_library(dir) === nothing
        @test_throws ArgumentError load_library(joinpath(dir,"missing"))
    end
end

end # Registry

# A name that two lab modules define differently needs the module's name; one that they define alike does not.
module CodeNamesA
x = 1
same = 5
end
module CodeNamesB
x = 2
same = 5
end
@testset "CodeNameLookup" begin
    mods = [CodeNamesA,CodeNamesB]
    check = v -> v isa Integer
    @test CHESSCore.lookup_named_value(mods,:same,check) == 5
    err = try CHESSCore.lookup_named_value(mods,:x,check); nothing catch e e end
    @test err isa AmbiguousEntryError
    @test occursin("CodeNamesA/x",sprint(showerror,err)) && occursin("CodeNamesB/x",sprint(showerror,err))
    @test CHESSCore.lookup_named_value(mods,:(CodeNamesB/x),check) == 2
    @test CHESSCore.lookup_named_value([CodeNamesA],:x,check) == 1
end

@testset "InteropChecks" begin
    function lib(name,deps,files)
        dir = mktempdir()
        project = "name = \"$name\"\nlibrary_schema = 1\n"
        isempty(deps) || (project *= "[deps]\n"*join(("$d = \"11111111-2222-3333-4444-000000000000\"" for d in deps),"\n")*"\n")
        write(joinpath(dir,"Project.toml"),project)
        mkpath(joinpath(dir,"library","materials"))
        for (f,text) in files
            write(joinpath(dir,"library","materials",f*".toml"),text)
        end
        load_library(joinpath(dir,"library"))
    end
    lib("ck_base",String[],["ck_same"=>"description = \"one\"\n","ck_differs"=>"description = \"base\"\n"])
    lib("ck_top",["ck_base"],["ck_same"=>"description = \"one\"\n","ck_differs"=>"description = \"top\"\n","ck_own"=>"description = \"own\"\n"])
    problems,inherited = CHESSCore._interop_problems("ck_top")
    @test length(problems) == 1 && occursin("ck_differs",only(problems)) && occursin("ck_base",only(problems))
    @test inherited == Set(["materials/ck_same","materials/ck_differs"])
    @test CHESSCore._interop_problems("ck_base") == (String[],Set{String}())
    # a library that does not depend on the other has nothing to compare against
    lib("ck_apart",String[],["ck_differs"=>"description = \"apart\"\n"])
    @test isempty(first(CHESSCore._interop_problems("ck_apart")))
    # a name with a slash
    register!(Material("ck/slash","d",100.0u"°C",missing,missing,(temperature = EstimateSource("test"),)))
    @test any(occursin("ck/slash",p) for p in first(CHESSCore._interop_problems("session")))
end

@testset "CollisionReport" begin
    report = collision_report()
    same = filter(r -> r.kind === :same_name && r.registry === :materials,report)
    row(n) = only(filter(r -> r.name == n,same))
    @test row("ck_same").identical && row("ck_same").libraries == ["ck_base","ck_top"]
    @test !row("ck_differs").identical && row("ck_differs").libraries == ["ck_apart","ck_base","ck_top"]
    @test all(r -> r.name != "ck_own",same)
    @test all(r -> "ck_top" in r.libraries,collision_report(library="ck_top") |> r -> filter(x -> x.kind === :same_name,r))
    # entries of different names that share a PubChem ID are look-alikes
    for (lib,name) in (("lookalike_a","ion_one"),("lookalike_b","ion_two"))
        dir = mktempdir()
        write(joinpath(dir,"Project.toml"),"name = \"$lib\"\nlibrary_schema = 1\n")
        mkpath(joinpath(dir,"library","species"))
        write(joinpath(dir,"library","species",name*".toml"),"display_name = \"$name\"\ncharge = 1\nformula = \"Li\"\npubchemid = 987654\n")
        load_library(joinpath(dir,"library"))
    end
    like = filter(r -> r.kind === :look_alike && r.registry === :species && "lookalike_a/ion_one" in r.entries,collision_report())
    @test only(like).entries == ["lookalike_a/ion_one","lookalike_b/ion_two"]
    @test occursin("987654",only(like).reason)
    @test isempty(filter(r -> r.kind === :look_alike && r.registry === :species && "lookalike_a/ion_one" in r.entries,
        collision_report(library="ck_top")))
end
