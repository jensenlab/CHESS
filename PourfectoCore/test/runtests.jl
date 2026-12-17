using PourfectoCore
using CHESSLibrary, PourfectoLibrary   # the libraries the tests plan with, through the _default configurations; PourfectoCore loads none itself
using Test, CHESSCore, Unitful, AbstractTrees, CSV, DataFrames , Random
using SCIP

PourfectoCore._default_optimizer[] = SCIP.Optimizer

# The solver-backed test_problems/*.jl files below each call pourfecto(...) (a real SCIP/HiGHS
# solve) at file top level, outside any @testset -- so their cost doesn't show up in the per-testset
# Time column, but dominates the full suite's wall-clock time. Set POURFECTO_SKIP_SOLVER_TESTS=true
# locally to skip them while iterating on source code; unset (or "false") runs everything, matching
# today's full/CI behavior.
const RUN_SOLVER_TESTS = get(ENV, "POURFECTO_SKIP_SOLVER_TESTS", "false") != "true"

import PourfectoCore: # from instruments folder
    SingleChannel, EightChannel

import PourfectoCore: # from types
    Configuration, Mask,
    head,pistons,aspirate_channels,dispense_channels,aspirate_mask,dispense_mask, asp, disp ,asp_positions, disp_positions, labware,
    AspNode, DispNode,
    Pourcast, transfers, flows

import PourfectoCore: # default_labware
    well_to_cartesian, cartesian_to_well

import PourfectoCore: #mask utils
    compute_positions, compute_mask_sizes, effective_head_size, mask_rules_for

import CHESSCore: # primitives now live in CHESSCore
    vc_to_stock, stock_to_vc, q_to_stock, stock_to_q

import PourfectoCore: # dataframe_interface.jl (Pourfecto-only composites)
    vc_to_q, q_to_vc

import PourfectoCore: # pourfecto_algorithms/helpers.jl
    normalize_inputs , check_inputs, well_connections, compute_flow_nodes, planning_concentration





include("compute_positions.jl")
include("masks.jl")
include("dataframe_interface.jl")
include("well_connections.jl")
include("in_place.jl")
include("human.jl")
include("library.jl")
include("labware_entries.jl")
include("protocols_ext.jl")

function all_planned_approx_target(p::Pourcast;kwargs...)
    ps = planned_stocks(p)
    ts = target_stocks(p)

    return all([isapprox(ps[i],ts[i];kwargs...) for i in eachindex(ps)])
end

@testset "Planning Concentration (Organism)" begin
    organism = Strain("test_strain")
    water = string_to_component("water",Liquid)
    culture = 5u"OD*mL" * organism + 100u"mL" * water

    @test planning_concentration(culture,organism) ≈ 0.05u"OD"
    @test planning_concentration(culture,organism) == uconvert(u"OD",CHESSCore.concentration(culture,organism)) # symmetric with concentration, unlike the Solid/Liquid cases, since Biomass is never dimension-ambiguous against a stock total

    empty_stock = 100u"mL" * water
    @test planning_concentration(empty_stock,organism) == 0u"OD" # organism absent from stock
end

include("test_problems/test_compilation.jl")
include("test_problems/nimbus_batching.jl")
include("test_problems/nimbus_four_channel_batching.jl")
include("effective_capacity.jl")
include("test_plotting/slotting_plots.jl")
include("actions.jl")
include("check_actions.jl")
include("minimum_split.jl")
include("cost_and_protocols.jl")
include("planners.jl")
include("well_order.jl")
include("compile_shot_counts.jl")
include("slotting_validation.jl")
include("tempest_stacker.jl")
include("precision.jl")
include("diagnostics.jl")
include("batching.jl")
include("slotting.jl")
include("tempest.jl")
include("instruments.jl")
include("small_helpers.jl")
include("plotting.jl")
include("display.jl")

if RUN_SOLVER_TESTS
    include("types.jl")
    include("exceptions.jl")
    include("compiler_helpers.jl")
    include("algorithm_helpers.jl")
    include("pourfecto.jl")
    include("json_interface.jl")
    include("json_roundtrip.jl")
    include("test_problems/checkerboard.jl")
    include("test_problems/organism_scheduling.jl")
    #include("test_problems/combinatorial_media.jl")
    include("test_problems/labware_stamping.jl")
    include("test_problems/mantis_pcr.jl")
    include("test_problems/minimum_shot.jl")
    include("test_problems/min_shots.jl")
    include("test_problems/min_counts.jl")
    include("test_problems/tempest_compilation.jl")
    include("test_problems/cobra_compilation.jl")
    include("test_problems/nimbus_compilation.jl")
    include("test_problems/nimbus_four_channel_compilation.jl")
    include("test_problems/in_place.jl")
end


