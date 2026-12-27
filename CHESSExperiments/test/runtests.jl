using Test, CHESSExperiments, PlateMaps, RunMaps, DataFrames, Random, CHESSCore, Unitful, CSV

#### minimal test lab for factor-parsing tests (mirrors CHESSCore/test/core_fixtures.jl's TestChemOrg)
module TestFactorLab
using CHESSCore, Unitful
const water = add_reagent!("water"; phase = :liquid, molar_mass = 18.015u"g/mol", density = 1.00u"g/mL", pubchemid = 962)
const dmso = add_reagent!("dmso"; phase = :liquid, display_name = "DMSO", molar_mass = 78.13u"g/mol", density = 1.1u"g/mL", pubchemid = 679)
const alanine = add_reagent!("alanine"; phase = :solid, molar_mass = 89.09u"g/mol", pubchemid = 5950)
end
CHESSCore.register_lab(TestFactorLab)
const test_reagent_context = [CHESSCore, TestFactorLab]
# Strains are registry entries looked up by internal name or alias.
CHESSCore.register!(Taxon("Examplococcus_alpha"; scientific_name = "Examplococcus alpha"))
CHESSCore.register!(StrainEntry("EAL_01"; taxon = "Examplococcus_alpha", display_name = "Examplococcus alpha 01"))

# A plate holding every run of `rm` in random wells.
function mock_platemap(wells, rm; rng = Xoshiro(1))
    occupant = Matrix{Union{Missing,Any}}(missing, size(wells))
    placed = collect(RunMaps.runs(rm))
    occupant[shuffle(rng, findall(wells))[1:length(placed)]] = placed
    return PlateMap{Any}(wells, occupant)
end

"""
    mock_runmap(n_runs, n_pos, n_neg) -> RunMap

Build a `RunMap` matching what `PlateArrays.PlateArray(wells, positives, negatives)` used to represent:
`n_runs` run nodes (identified `1:n_runs`, the design-row convention `CHESSExperimentsRunMapsExt`
requires), each densely linked to `n_pos` shared `:positive` and `n_neg` shared `:negative` control nodes
-- any run is scored by its nearest control of a role, matching the old plate-wide shared-control-pool
semantics.
"""
function mock_runmap(n_runs::Int, n_pos::Int, n_neg::Int)
    rm = RunMap{Any}()
    for i in 1:n_runs
        add_run!(rm, i)
        for p in 1:n_pos
            link!(rm, i, Symbol("pos$p"), :positive)
        end
        for n in 1:n_neg
            link!(rm, i, Symbol("neg$n"), :negative)
        end
    end
    return rm
end

@testset "Experiment construction" begin
    matrix = DataFrame(carbon_source = ["glucose", "glucose", "acetate"], temperature = [30, 30, 37])
    experiment = Experiment(matrix; name = "growth_curve", metadata = Dict(:incubation_hours => 24))
    @test get_parameter(experiment, :name) == "growth_curve"
    @test experiment.design === matrix
    @test isnothing(layout(experiment))
    @test experiment.metadata[:incubation_hours] == 24

    # replication is structural: the same treatment repeated as multiple rows
    @test nrow(experiment.design) == 3
    @test count(==(("glucose", 30)), zip(experiment.design.carbon_source, experiment.design.temperature)) == 2

    unnamed = Experiment(matrix)
    @test !haskey(unnamed.metadata, :name)
end

@testset "ParameterKind registry" begin
    register_parameter!(:dummy_test_positive_controls, Int; default = 0)
    register_parameter!(:dummy_test_required_param, String)
    register_parameter!(:dummy_test_validated_param, Int; default = 1, validator = x -> x > 0)

    matrix = DataFrame(x = [1])
    expt_default = Experiment(matrix)
    @test get_parameter(expt_default, :dummy_test_positive_controls) == 0

    expt_set = Experiment(matrix; metadata = Dict(:dummy_test_positive_controls => 8))
    @test get_parameter(expt_set, :dummy_test_positive_controls) == 8

    @test_throws ArgumentError get_parameter(expt_default, :dummy_test_required_param)

    expt_wrong_type = Experiment(matrix; metadata = Dict(:dummy_test_positive_controls => "eight"))
    @test_throws ArgumentError get_parameter(expt_wrong_type, :dummy_test_positive_controls)

    expt_bad_validation = Experiment(matrix; metadata = Dict(:dummy_test_validated_param => -1))
    @test_throws ArgumentError get_parameter(expt_bad_validation, :dummy_test_validated_param)
    @test get_parameter(expt_default, :dummy_test_validated_param) == 1 # falls back to default, which passes validation trivially since absent

    @test_throws DuplicateRegistrationError register_parameter!(:dummy_test_positive_controls, Int)
    @test_throws KeyError get_parameter(expt_default, :never_registered)

    # with_parameter: copy-on-write, doesn't require prior registration
    updated = with_parameter(expt_default, :dummy_test_positive_controls, 42)
    @test get_parameter(updated, :dummy_test_positive_controls) == 42
    @test get_parameter(expt_default, :dummy_test_positive_controls) == 0 # original untouched
    updated2 = with_parameter(expt_default, :never_registered_either, "raw value")
    @test updated2.metadata[:never_registered_either] == "raw value"
end

@testset "get_parameter default handling (the bug fix)" begin
    # a DataFrame-typed parameter defaulting to `nothing` must not be type-checked against its own
    # default -- only a value actually present in metadata gets type/validator-checked
    matrix = DataFrame(x = [1])
    expt = Experiment(matrix)
    @test isnothing(get_parameter(expt, :layout)) # :layout is registered by CHESSExperiments itself
    @test isnothing(layout(expt))
end

@testset "QCMethod registry" begin
    struct DummyMethod2 <: QCMethod
        value::Int
    end

    @test register_qc_method!(:dummy_test_method_2, DummyMethod2) === DummyMethod2
    @test qc_method(:dummy_test_method_2) === DummyMethod2
    @test :dummy_test_method_2 in qc_methods()
    @test_throws DuplicateRegistrationError register_qc_method!(:dummy_test_method_2, DummyMethod2)
end

@testset "schedule_layout (via RunMaps/PlateMaps extension)" begin
    matrix = DataFrame(carbon_source = ["glucose", "acetate"])
    experiment = Experiment(matrix; name = "scheduling_test", metadata = Dict(:positive_controls => 1, :negative_controls => 1))

    wells = trues(2, 2)
    rm = mock_runmap(2, 1, 1)
    pm = mock_platemap(wells, rm)

    scheduled = schedule_layout(experiment, pm, rm; labware = "plate1")
    @test get_parameter(scheduled, :name) == get_parameter(experiment, :name)
    @test scheduled.design === experiment.design
    @test !isnothing(layout(scheduled))

    lay = layout(scheduled)
    @test Set(Symbol.(names(lay))) == Set(CHESSExperiments.LAYOUT_COLUMNS)
    @test count(lay.run) == 2
    @test sort(collect(skipmissing(lay.run_index))) == [1, 2]
    @test all(lay.labware .== "plate1")
    @test all(ismissing, lay.location_id)
    @test all(d -> d isa Dict{Symbol,Any} && isempty(d), lay.metadata)

    @test get_parameter(scheduled, :run_map) == [rm]
    @test get_parameter(scheduled, :plate_maps) == [Pair("plate1", pm)]

    bad_experiment = Experiment(DataFrame(x = [1, 2, 3]); name = "mismatched")
    @test_throws ArgumentError schedule_layout(bad_experiment, pm, rm)
end

@testset "run_index tracks node identity regardless of well placement" begin
    # replaces an earlier PlateArrays-era regression test for run_order="random" -- there's no separate
    # ordering to get wrong anymore, since a well's run_index *is* whichever design-row node landed on
    # it. This just confirms that invariant holds across different placements of the same RunMap.
    matrix = DataFrame(x = 1:6)
    experiment = Experiment(matrix; name = "placement_test")

    wells = trues(2, 3)
    rm = mock_runmap(6, 0, 0)

    scheduled_a = schedule_layout(experiment, mock_platemap(wells, rm; rng = Xoshiro(1)), rm)
    scheduled_b = schedule_layout(experiment, mock_platemap(wells, rm; rng = Xoshiro(2)), rm)

    for scheduled in (scheduled_a, scheduled_b)
        lay = layout(scheduled)
        @test sort(collect(skipmissing(lay.run_index))) == collect(1:6)
    end
end

@testset "schedule_layout across multiple plates" begin
    experiment = Experiment(DataFrame(x = 1:10); name = "multiplate_test")
    rm = mock_runmap(10, 0, 0)
    first_, second = RunMap{Any}(), RunMap{Any}()
    foreach(i -> add_run!(first_, i), 1:6)
    foreach(i -> add_run!(second, i), 7:10)
    wells = trues(2, 4)

    scheduled = schedule_layout(experiment, ["a" => mock_platemap(wells, first_), "b" => mock_platemap(wells, second)], rm)
    lay = layout(scheduled)
    @test count(lay.run) == 10
    @test sort(collect(skipmissing(lay.run_index))) == collect(1:10)

    @test_throws ArgumentError schedule_layout(experiment, Pair{Missing,PlateMap}[], rm)
end

@testset "Factor types and registry" begin
    @test_throws ArgumentError ContinuousFactor(:bad_dest_test; destination = :organism)
    @test_throws ArgumentError CategoricalFactor(:bad_dest_test2; levels = () -> (:a, :b), destination = :reagent)
    @test_throws ArgumentError CategoricalFactor(:bad_dest_test3; levels = () -> (:a, :b), destination = :organism) # :organism columns are resolved structurally now, not a CategoricalFactor destination

    atmosphere = CategoricalFactor(:atmosphere_test; levels = () -> (:aerobic, :anaerobic), blocking = true, destination = :condition)
    register_factor!(atmosphere)
    @test get_factor(:atmosphere_test) === atmosphere
    @test is_blocking(atmosphere)
    @test destination(atmosphere) == :condition
    @test factor_levels(atmosphere) == (:aerobic, :anaerobic)
    @test_throws DuplicateRegistrationError register_factor!(atmosphere)
    @test_throws KeyError get_factor(:never_registered_factor_test)

    register_factor!(ContinuousFactor(:temperature_test; blocking = true, destination = :condition))
end

@testset "factor classification" begin
    @test factor_destination(:alanine; reagent_context = test_reagent_context) == :reagent
    @test factor_destination(:atmosphere_test; reagent_context = test_reagent_context) == :condition
    @test factor_destination(:EAL_01) == :organism
    @test_throws ArgumentError factor_destination(:never_a_factor_or_reagent; reagent_context = test_reagent_context)

    cols = classify_columns([:alanine, :atmosphere_test, :EAL_01]; reagent_context = test_reagent_context)
    @test cols.reagent == [:alanine]
    @test cols.condition == [:atmosphere_test]
    @test cols.organism == [:EAL_01]
end

@testset "resolve_stock: absolute mass/volume/molarity" begin
    row = (alanine = 10.0, dmso = 5.0)
    stock, orgs = resolve_stock(row, [:alanine, :dmso], Symbol[];
        units = Dict(:alanine => "g", :dmso => "mL"), reagent_context = test_reagent_context)
    @test isempty(orgs)
    @test stock isa CHESSCore.Solution
    @test CHESSCore.quantity(stock, TestFactorLab.alanine) ≈ 10u"g"
    @test CHESSCore.quantity(stock, TestFactorLab.dmso) ≈ 5u"mL"

    row_molar = (alanine = 10.0,)
    stock_m, _ = resolve_stock(row_molar, [:alanine], Symbol[];
        units = Dict(:alanine => "mM"), reagent_context = test_reagent_context, total_volume = 200u"mL")
    @test stock_m isa CHESSCore.Mixture
    expected_mass = uconvert(u"g", 10u"mM" * 200u"mL" * 89.09u"g/mol")
    @test CHESSCore.quantity(stock_m, TestFactorLab.alanine) ≈ expected_mass
end

@testset "resolve_stock: underdetermined and solvent shortcut" begin
    row = (alanine = 5.0,)
    @test_throws ArgumentError resolve_stock(row, [:alanine], Symbol[];
        units = Dict(:alanine => "percent"), reagent_context = test_reagent_context)

    row2 = (alanine = 10.0, dmso = 20.0)
    stock2, _ = resolve_stock(row2, [:alanine, :dmso], Symbol[];
        units = Dict(:alanine => "g", :dmso => "mL"),
        reagent_context = test_reagent_context, total_volume = 200u"mL", solvent = :water)
    @test CHESSCore.quantity(stock2, TestFactorLab.dmso) ≈ 20u"mL"
    @test CHESSCore.quantity(stock2, TestFactorLab.water) ≈ 180u"mL"

    row3 = (dmso = 250.0,)
    @test_throws ArgumentError resolve_stock(row3, [:dmso], Symbol[];
        units = Dict(:dmso => "mL"), reagent_context = test_reagent_context, total_volume = 200u"mL", solvent = :water)
end

@testset "resolve_stock: organism promotes to Culture" begin
    # organism factors work like reagent factors now: the column name (:EAL_01) IS the organism,
    # and the cell value is a Biomass magnitude (paired with a unit), not a strain-name string.
    row = (alanine = 10.0, EAL_01 = 0.5)
    stock, orgs = resolve_stock(row, [:alanine], [:EAL_01];
        units = Dict(:alanine => "g", :EAL_01 => "OD*mL"), reagent_context = test_reagent_context)
    @test stock isa CHESSCore.Culture
    @test haskey(CHESSCore.organisms(stock), Strain("EAL_01"))
    @test CHESSCore.organisms(stock)[Strain("EAL_01")] == 0.5u"OD*mL"
    @test orgs[:EAL_01] == 0.5

    row_missing = (alanine = 10.0, EAL_01 = missing)
    stock_no_org, orgs2 = resolve_stock(row_missing, [:alanine], [:EAL_01];
        units = Dict(:alanine => "g", :EAL_01 => "OD*mL"), reagent_context = test_reagent_context)
    @test stock_no_org isa CHESSCore.Mixture
    @test ismissing(orgs2[:EAL_01])
end

@testset "names with several meanings in a design" begin
    # two libraries that define one strain name differently, as library/name
    function strain_library(name, display)
        dir = mktempdir()
        write(joinpath(dir, "Project.toml"), "name = \"$name\"\nlibrary_schema = 1\n")
        mkpath(joinpath(dir, "library", "strains"))
        write(joinpath(dir, "library", "strains", "AMB_01.toml"), "display_name = \"$display\"\ntaxon = \"Examplococcus_alpha\"\n")
        CHESSCore.load_library(joinpath(dir, "library"))
    end
    strain_library("DesignLibA", "Ambiguous strain from A")
    strain_library("DesignLibB", "Ambiguous strain from B")
    @test_throws CHESSCore.AmbiguousEntryError CHESSCore.find_strain("AMB_01")
    @test_throws CHESSCore.AmbiguousEntryError factor_destination(:AMB_01; reagent_context = test_reagent_context)
    err = try factor_destination(:AMB_01; reagent_context = test_reagent_context); nothing catch e e end
    @test occursin("DesignLibA/AMB_01", sprint(showerror, err)) && occursin("DesignLibB/AMB_01", sprint(showerror, err))
    # library/name picks one
    @test factor_destination(Symbol("DesignLibB/AMB_01"); reagent_context = test_reagent_context) == :organism
    @test classify_columns([Symbol("DesignLibA/AMB_01"), :alanine]; reagent_context = test_reagent_context).organism == [Symbol("DesignLibA/AMB_01")]
    stock, _ = resolve_stock(NamedTuple{(:alanine, Symbol("DesignLibA/AMB_01"))}((10.0, 0.5)), [:alanine], [Symbol("DesignLibA/AMB_01")];
        units = Dict(:alanine => "g", Symbol("DesignLibA/AMB_01") => "OD*mL"), reagent_context = test_reagent_context)
    @test only(keys(CHESSCore.organisms(stock))).name == "DesignLibA/AMB_01"
    # a reagent two modules define differently (constants without registry entries)
    @eval module AmbiguousReagentsA
        using CHESSCore, Unitful
        const global amb_reagent = CHESSCore.Solid("Amb reagent",100.0u"g/mol",missing)
    end
    @eval module AmbiguousReagentsB
        using CHESSCore, Unitful
        const global amb_reagent = CHESSCore.Solid("Amb reagent",200.0u"g/mol",missing)
    end
    context = [CHESSCore, AmbiguousReagentsA, AmbiguousReagentsB]
    @test_throws CHESSCore.AmbiguousEntryError factor_destination(:amb_reagent; reagent_context = context)
    @test factor_destination(Symbol("AmbiguousReagentsB/amb_reagent"); reagent_context = context) == :reagent
end

@testset "resolve_conditions" begin
    row = (atmosphere_test = :aerobic, temperature_test = 37.0)
    conds = resolve_conditions(row, [:atmosphere_test, :temperature_test])
    @test conds[:atmosphere_test] == :aerobic
    @test conds[:temperature_test] == 37.0

    bad_row = (atmosphere_test = :nitrogen_only, temperature_test = 37.0)
    @test_throws ArgumentError resolve_conditions(bad_row, [:atmosphere_test])
end

@testset "parse_design" begin
    mktempdir() do dir
        path = joinpath(dir, "design.csv")
        write(path, "Ala (g),EAL_01 (OD*mL)\n10,0.5\n5,1.0\n")

        # organism columns are resolved structurally now (like reagents): the column name IS the
        # organism, and its unit lives in `units` rather than a `values` string-translation.
        cmap = DesignColumnMap(
            columns = Dict("Ala (g)" => :alanine, "EAL_01 (OD*mL)" => :EAL_01),
            units = Dict(:alanine => "g", :EAL_01 => "OD*mL"),
        )
        expt = parse_design(path; column_map = cmap, reagent_context = test_reagent_context)
        @test Set(propertynames(expt.design)) == Set([:alanine, :EAL_01])
        @test expt.design.alanine == [10, 5]
        @test expt.design.EAL_01 == [0.5, 1.0]
        @test get_parameter(expt, :column_map) === cmap

        bad_path = joinpath(dir, "bad.csv")
        write(bad_path, "Mystery,Ala (g)\nfoo,10\n")
        @test_throws ArgumentError parse_design(bad_path; column_map = cmap, reagent_context = test_reagent_context)
    end
end

@testset "partition_by_blocking" begin
    matrix = DataFrame(
        atmosphere_test = [:aerobic, :aerobic, :anaerobic, :anaerobic],
        temperature_test = [37.0, 37.0, 37.0, 30.0],
        strain_test = fill("EAL_01", 4),
    )
    experiment = Experiment(matrix)
    blocking_cols, groups = partition_by_blocking(experiment)
    @test Set(blocking_cols) == Set([:atmosphere_test, :temperature_test])
    @test length(groups) == 3 # (aerobic,37), (anaerobic,37), (anaerobic,30)
    @test sort(vcat([g.rows for g in groups]...)) == 1:4
    @test sum(length(g.rows) for g in groups) == 4

    # no blocking factors present as columns -> everything lands in one group
    plain = Experiment(DataFrame(x = 1:3))
    plain_cols, plain_groups = partition_by_blocking(plain)
    @test isempty(plain_cols)
    @test length(plain_groups) == 1
    @test only(plain_groups).rows == [1, 2, 3]
end

@testset "schedule_blocked_layout" begin
    matrix = DataFrame(
        atmosphere_test = [:aerobic, :aerobic, :anaerobic, :anaerobic],
        EAL_01 = [0.5, 0.5, 0.5, missing],
    )
    experiment = Experiment(matrix; metadata = Dict(
        :positive_controls => 1, :negative_controls => 1,
        :column_map => DesignColumnMap(units = Dict(:EAL_01 => "OD*mL")),
    ))

    strategy = PlacementStrategy(allowed = trues(2, 4)) # 8 wells/plate
    scheduled = schedule_blocked_layout(experiment, strategy;
        reagent_context = test_reagent_context)

    lay = layout(scheduled)
    @test count(lay.run) == 4
    @test sort(collect(skipmissing(lay.run_index))) == [1, 2, 3, 4]
    @test length(unique(skipmissing(lay.run_index))) == 4

    pcond = get_parameter(scheduled, :plate_conditions)
    @test length(unique(values(pcond))) == 2 # two distinct blocking groups
    @test all(haskey(cond, :atmosphere_test) for cond in values(pcond))

    wcond = get_parameter(scheduled, :well_conditions)
    @test length(wcond) == 4
    @test all(haskey(v, :EAL_01) for v in values(wcond))

    row4 = only(filter(r -> !ismissing(r.run_index) && r.run_index == 4, eachrow(lay)))
    @test ismissing(wcond[(row4.labware, row4.well)][:EAL_01])

    row1 = only(filter(r -> !ismissing(r.run_index) && r.run_index == 1, eachrow(lay)))
    @test wcond[(row1.labware, row1.well)][:EAL_01] == 0.5

    # an infeasible group (zero usable wells, but rows to place) errors clearly, naming the group
    huge = Experiment(DataFrame(atmosphere_test = fill(:aerobic, 20)); metadata = Dict(:positive_controls => 0, :negative_controls => 0))
    @test length(layout(schedule_blocked_layout(huge, strategy)).run) == 24 # three 8-well plates

    # a control role that the strategy does not copy is an error
    uncopied = Experiment(DataFrame(atmosphere_test = [:aerobic, :aerobic], control_role = [missing, :positive]))
    @test_throws ArgumentError schedule_blocked_layout(uncopied, strategy)
end

@testset "expand_control_templates" begin
    matrix = DataFrame(
        atmosphere_test = [:aerobic, :anaerobic, :aerobic, missing],
        temperature_test = [37.0, 37.0, 30.0, missing],
        control_role = [missing, missing, missing, :positive],
    )
    experiment = Experiment(matrix)
    expanded = expand_control_templates(experiment)
    @test nrow(expanded.design) == 6 # 3 samples + 3 expanded control copies (one per distinct combo)
    controls = filter(r -> !ismissing(r.control_role), eachrow(expanded.design))
    @test length(controls) == 3
    combos = Set((r.atmosphere_test, r.temperature_test) for r in controls)
    @test combos == Set([(:aerobic, 37.0), (:anaerobic, 37.0), (:aerobic, 30.0)])

    # a sample row missing a blocking value (no :control_role) is an error
    bad = Experiment(DataFrame(atmosphere_test = [:aerobic, missing], temperature_test = [37.0, 37.0]))
    @test_throws ArgumentError expand_control_templates(bad)

    # no control templates at all -> passthrough, unchanged
    plain = Experiment(DataFrame(atmosphere_test = [:aerobic], temperature_test = [37.0]))
    @test expand_control_templates(plain) === plain

    # a control with no wildcard cells at all is kept exactly as the one row it is
    single = Experiment(DataFrame(
        atmosphere_test = [:aerobic, :aerobic],
        temperature_test = [37.0, 37.0],
        control_role = [missing, :blank],
    ))
    @test nrow(expand_control_templates(single).design) == 2
end

@testset "expand_control_templates: partial wildcard keeps its own fixed values, joins via :_block_key" begin
    # a "no carbon source" style negative control: wildcards only atmosphere_test, but its own
    # temperature_test is fixed at 0.0 -- a value no sample shares -- yet it must still join every
    # real (atmosphere_test, temperature_test) block, not end up in its own dead-end partition.
    matrix = DataFrame(
        atmosphere_test = [:aerobic, :anaerobic, missing],
        temperature_test = [37.0, 30.0, 0.0],
        control_role = [missing, missing, :negative],
    )
    experiment = Experiment(matrix)
    expanded = expand_control_templates(experiment)
    @test nrow(expanded.design) == 4 # 2 samples + 2 expanded control copies (one per real block)

    controls = filter(r -> !ismissing(r.control_role), eachrow(expanded.design))
    @test length(controls) == 2
    # temperature_test stays fixed at 0.0 on every expanded copy -- never overwritten
    @test all(r -> r.temperature_test == 0.0, controls)
    # atmosphere_test (the true wildcard) varies to match each real block
    @test Set(r.atmosphere_test for r in controls) == Set([:aerobic, :anaerobic])
    # :_block_key records which REAL block each control joins, even though its own temperature_test
    # disagrees with that block's real value
    keys = Set(r._block_key for r in controls)
    @test keys == Set([(:aerobic, 37.0), (:anaerobic, 30.0)])

    blocking_cols, groups = partition_by_blocking(expanded)
    @test length(groups) == 2 # 2 real blocks, NOT 4 (which plain value-equality grouping would give)
    for g in groups
        @test length(g.rows) == 2 # one sample + one control per block
    end
end

@testset "schedule_blocked_layout with duplicates and real controls" begin
    matrix = DataFrame(
        atmosphere_test = [:aerobic, :aerobic, missing],
        control_role = [missing, missing, :positive],
        duplicates = [2, missing, missing],
    )
    experiment = Experiment(matrix)

    # exactly 4 wells: 2 samples + 1 control + 1 duplicate well
    strategy = controls_then_random([:positive]; allowed = trues(2, 2))
    scheduled = schedule_blocked_layout(experiment, strategy;
        reagent_context = test_reagent_context)

    lay = layout(scheduled)
    @test count(lay.run) == 3 # samples 1,2 + the expanded control row, each placed exactly once
    @test count(.!lay.run) == 1 # the one extra :duplicate well for row 1

    rms = get_parameter(scheduled, :run_map)
    @test length(rms) == 1 # one blocking group -- only :aerobic appears after expansion
    rm = only(rms)
    @test length(RunMaps.linked_runs(rm, 1; type = :duplicate)) == 1
    # edges run sample -> control (not control -> sample), since aggregate/normalize/flag query
    # linked_runs with the SAMPLE as anchor to find its control group
    @test RunMaps.linked_runs(rm, 1; type = :positive) == [3]
    @test RunMaps.linked_runs(rm, 2; type = :positive) == [3]
    @test length(RunMaps.linking_runs(rm, 3; type = :positive)) == 3 # both samples and the replicate well

    pms = get_parameter(scheduled, :plate_maps)
    @test length(pms) == 1
end

@testset "dna: design columns" begin
    name = Symbol("dna:pDesign")
    @test CHESSExperiments.factor_destination(name) == :reagent
    stock, _ = CHESSExperiments.resolve_stock(Dict(name => 2.0), [name], Symbol[]; units = Dict(name => "µg"))
    @test stock ≈ 2u"µg" * DNA("pDesign")
end

@testset "schedule_blocked_layout: controls per strain, per plate, and water" begin
    register_factor!(CategoricalFactor(:strain_link_test; levels = () -> ("a", "b"), destination = :condition))
    matrix = DataFrame(
        strain_link_test = ["a", "a", "b", "b", "a", "b", missing],
        control_role = [missing, missing, missing, missing, "positive", :positive, :water],
        duplicates = [missing, missing, missing, missing, 3, 3, missing],
    )
    experiment = Experiment(matrix)
    strategy = controls_then_random([:positive]; allowed = inner_wells(8, 12))
    scheduled = schedule_blocked_layout(experiment, strategy; link_by = [:strain_link_test],
        surrounding = [:water => :unused], reagent_context = test_reagent_context)

    design = scheduled.design
    @test count(r -> !ismissing(r) && Symbol(r) == :positive, design.control_role) == 6  # one row per control well
    @test count(isequal(:water), design.control_role) == 96 - 10
    lay = layout(scheduled)
    @test count(lay.run) == nrow(design)

    rm = only(get_parameter(scheduled, :run_map))
    for s in 1:4
        linked = RunMaps.linked_runs(rm, s; type = :positive)
        @test length(linked) == 3
        @test all(design.strain_link_test[c] == design.strain_link_test[s] for c in linked)
    end

    plan = plate_plan(scheduled)
    @test plan.plates == last.(get_parameter(scheduled, :plate_maps))
    @test maximum(only(plan.blocks)) == 2 # one block per strain
end

# A labware product with a fused `rows` x `cols` well grid, or no wells (`rows == 0`).
function test_plate_product(name,rows,cols)
    estimate = "kind = \"estimate\"\norigin = \"CHESSExperiments test fixture\"\n"
    slots = rows == 0 ? "" : """
[[layout.slots]]
builder = "grid"
origin_x = "10 mm"
origin_y = "10 mm"
pitch_x = "9 mm"
pitch_y = "9 mm"
rows = $rows
cols = $cols
fused = true
"""
    layout = rows == 0 ? "" : "[layout]\n$slots\n[layout.source]\n$estimate"
    well = rows == 0 ? "" : "[well]\ncapacity = \"200 µL\"\n[well.source]\n$estimate"
    mktempdir() do dir
        file = joinpath(dir,name*".toml")
        write(file,"""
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
$estimate
$layout
$well
""")
        return CHESSCore.register!(CHESSCore.load_entry(CHESSCore.LabwareProduct,file))
    end
end

@testset "fill_plates!" begin
    register_factor!(ContinuousFactor(:fill_volume_test; destination = :condition))
    experiment = Experiment(DataFrame(fill_volume_test = [10.0, 20.0], duplicates = [2, 1]))
    scheduled = schedule_blocked_layout(experiment, PlacementStrategy(allowed = trues(2, 2));
        reagent_context = test_reagent_context)
    product = test_plate_product("CEFillPlate", 2, 2)
    plates = Dict(label => CHESSCore.build_location(product, label)
                  for label in first.(get_parameter(scheduled, :plate_maps)))
    fill_plates!(plates, scheduled, row -> row.fill_volume_test * u"µL" * TestFactorLab.water)
    volumes = [CHESSCore.quantity(CHESSCore.stock(w), TestFactorLab.water) for w in CHESSCore.wells(only(values(plates)))
               if !(CHESSCore.stock(w) isa CHESSCore.Empty)]
    @test sort(volumes) == [10u"µL", 10u"µL", 20u"µL"]
end
