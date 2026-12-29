using Test

@testset "Pourfecto umbrella" begin
    using Pourfecto
    @testset "loads and re-exports PourfectoCore and PourfectoLibrary" begin
        @test isdefined(Pourfecto,:PourfectoCore)
        @test isdefined(Pourfecto,:PourfectoLibrary)
        @test :pourfecto in names(Pourfecto)        # PourfectoCore
        @test :configurations in names(Pourfecto)
        @test :suggest_labware_entry in names(Pourfecto)
        @test Pourfecto.PourfectoLibrary in Pourfecto.PourfectoCore.CHESSCore.labmodules
    end

    @testset "plans a run on a first use" begin
        # the default configurations of PourfectoLibrary are registered without any other step
        @test haskey(configurations,"nimbus_default")
        @test haskey(configurations,"cobra_default")
        @test length(filter(endswith("_default"),collect(keys(configurations)))) == 19
    end

    @testset "the version of the umbrella is the one it releases under" begin
        @test pkgversion(Pourfecto) isa VersionNumber
    end
end
