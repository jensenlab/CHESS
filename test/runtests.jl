using CHESS, Test
using Pourfecto, PlateMaps, RunMaps   # add-ons, loaded on top of CHESS

@testset "CHESS re-exports CHESSCore/CHESSDatabase/CHESSLibrary" begin
    # CHESSCore's own (real) exports come through directly
    @test CHESS.LabwareProduct isa DataType
    @test CHESS.Liquid isa DataType

    # CHESSDatabase's exports come through directly
    @test isdefined(CHESS,:upload)

    # CHESSLibrary intentionally exports very little (see the namespace-hygiene work in
    # earlier plans) -- its constants are reached by qualifying through the reexported submodule
    @test CHESS.CHESSLibrary.water isa CHESSCore.Liquid
    @test CHESS.lookup_product("WP96") isa CHESSCore.LabwareProduct

    # the collision-safe string macros (@loc_str/@stock_str/etc.) and registry_summary are real
    # CHESSCore exports, so they come through CHESS directly too
    @test isdefined(CHESS,Symbol("@stock_str"))
    @test CHESS.registry_summary === CHESSCore.registry_summary
end

@testset "CHESS reexports Unitful -- no separate `using Unitful` needed" begin
    @test 5u"g" isa Unitful.Quantity
    @test uconvert(u"kg",5u"g") == (1//200)u"kg"
    loc = GenericLocation(nothing,"loc")
    @test set_attribute!(loc,CHESS.CHESSLibrary.Temperature(20u"°C")) === nothing
end

@testset "bare `parent` works with nothing but `using CHESS` -- no AbstractTrees needed" begin
    @test parent === Base.parent # not shadowed/ambiguous against AbstractTrees.parent
    root = GenericLocation(nothing,"root")
    child = GenericLocation(nothing,"child")
    move_into!(root,child)
    @test parent(root) === nothing
    @test parent(child) === root
end

const REEXPORTED = [CHESS.Unitful, CHESS.CHESSCore, CHESS.CHESSDatabase, CHESS.CHESSLibrary, CHESS.CHESSRendering,
                    CHESS.CHESSParsers, CHESS.CHESSExperiments, CHESS.CHESSProcessing, CHESS.CHESSProtocols]

# The names that two of `mods` export as different bindings.
function export_collisions(mods)
    seen = Dict{Symbol,Tuple{Module,Any}}()
    clashes = Tuple{Symbol,Module,Module}[]
    for m in mods, n in names(m)
        Base.isexported(m, n) || continue   # `names` also lists public names, which `using` does not import
        n === nameof(m) && continue
        isdefined(m, n) || continue
        v = getfield(m, n)
        if haskey(seen, n)
            other, ov = seen[n]
            ov === v || push!(clashes, (n, other, m))
        else
            seen[n] = (m, v)
        end
    end
    return clashes
end

@testset "CHESS re-exports the CHESS-prefixed session libraries" begin
    @test CHESS.Experiment isa DataType
    @test CHESS.parse_instrument_file isa Function
    @test CHESS.aggregate isa Function
    @test CHESS.register_step_type! isa Function
    @test CHESS.grid_scene isa Function
    @test !isdefined(CHESS, :CHESSAuthoring)
    # the names that CHESSProtocols and CHESSProcessing both once defined stay distinct
    @test CHESS.resolve === CHESSProcessing.resolve
    @test CHESS.resolve_ref === CHESSProtocols.resolve_ref
    @test CHESS.DuplicateStepTypeError === CHESSProtocols.DuplicateStepTypeError
    @test CHESS.DuplicateRegistrationError === CHESSExperiments.DuplicateRegistrationError
end

@testset "no two re-exported modules export the same name as different bindings" begin
    clashes = export_collisions(REEXPORTED)
    @test isempty(clashes)
    isempty(clashes) || @info "export collisions" clashes
end

@testset "add-on exports do not collide with CHESS" begin
    for addon in (Pourfecto, PourfectoCore, PlateMaps, RunMaps)
        clashes = export_collisions(vcat(REEXPORTED, [addon]))   # empty allowlist
        @test isempty(clashes)
        isempty(clashes) || @info "add-on collisions" addon clashes
    end
    # PourfectoCore extends the CHESSProtocols function: one binding with both method kinds
    @test Pourfecto.compile === CHESSProtocols.compile
    @test CHESS.compile === CHESSProtocols.compile
    sigs = [m.sig for m in methods(CHESS.compile)]
    @test any(s -> s <: Tuple{Any,CHESSProtocols.Protocol,Vararg}, sigs)
    @test any(s -> s <: Tuple{Any,AbstractString,PourfectoCore.Pourcast}, sigs)
end

# The exported names of `m` (without its own name) that `other` also exports as a different binding.
# A name bound to the same object (an `import Base: merge` style extension) is not a collision.
function shadowed_exports(m, other)
    out = Symbol[]
    for n in names(m)
        Base.isexported(m, n) && n !== nameof(m) && isdefined(m, n) || continue
        Base.isexported(other, n) && isdefined(other, n) && getfield(other, n) !== getfield(m, n) && push!(out, n)
    end
    return out
end

@testset "no exported name shadows a name that Base exports" begin
    for m in vcat(REEXPORTED, [Pourfecto, PourfectoCore, PlateMaps, RunMaps])
        clashes = shadowed_exports(m, Base)
        @test isempty(clashes)
        isempty(clashes) || @info "exports that shadow Base" m clashes
    end
    # extending a Base function through `import Base: ...` is the one allowed case
    @test CHESSProcessing.merge === Base.merge
end

@testset "no exported name collides with a name that Unitful exports" begin
    for m in vcat(setdiff(REEXPORTED, [CHESS.Unitful]), [Pourfecto, PourfectoCore, PlateMaps, RunMaps])
        clashes = shadowed_exports(m, CHESS.Unitful)
        @test isempty(clashes)
        isempty(clashes) || @info "exports that collide with Unitful" m clashes
    end
end
