"""
    PlacementMethod

What a placement step optimizes. A method is added by defining a subtype and one function,
[`role_score`](@ref).
"""
abstract type PlacementMethod end

"""
    RandomFill()

Put runs in random free wells of their block.
"""
struct RandomFill <: PlacementMethod end

"""
    Coverage()

Minimize the farthest distance from a well of the block to its nearest run of the role, and then the
average distance.
"""
struct Coverage <: PlacementMethod end

"""
    MeanDistance()

Minimize the average distance from a well of the block to its nearest run of the role. Ties are broken by the farthest distance.
"""
struct MeanDistance <: PlacementMethod end

"""
    Maximin()

Maximize the smallest distance between runs of one role. It favors the edges of the block.
"""
struct Maximin <: PlacementMethod end

"""
    LatinHypercube()

Balance each role across the rows and columns of the block.
"""
struct LatinHypercube <: PlacementMethod end

"""
    Hybrid(alpha = 0.5)

Weigh the average distance to the nearest run, as in [`MeanDistance`](@ref) (`alpha`), against a row and
column balance score, as in [`LatinHypercube`](@ref) (`1 - alpha`). Ties are broken by the farthest
distance. This is the default for controls.
"""
struct Hybrid <: PlacementMethod
    alpha::Float64
    Hybrid(alpha = 0.5) = 0 <= alpha <= 1 ? new(alpha) : throw(ArgumentError("alpha must be between 0 and 1"))
end

"""
    PlacementSolver

How a placement method is optimized.
"""
abstract type PlacementSolver end

"""
    ExchangeSearch(; restarts = 30, patience = 8)

Improve a placement by moving one run at a time, from several starting placements. The search stops
after `patience` starts without improvement.
"""
Base.@kwdef struct ExchangeSearch <: PlacementSolver
    restarts::Int = 30
    patience::Int = 8
end

"""
    IntegerProgram(; time_limit = 10.0)

Solve a [`Coverage`](@ref) or [`MeanDistance`](@ref) step as an integer program with Gurobi.
"""
Base.@kwdef struct IntegerProgram <: PlacementSolver
    time_limit::Float64 = 10.0
end

"""
    PlacementStep(roles, method, solver)

One step of a strategy: the roles it places and how. Built with [`spread`](@ref) or
[`randomly`](@ref).
"""
struct PlacementStep
    roles::Vector{Symbol}
    method::PlacementMethod
    solver::PlacementSolver
end

_roles(r::Symbol) = [r]
_roles(r) = collect(Symbol, r)

"""
    spread(roles, method = Hybrid(); solver = ExchangeSearch())

A step that places `roles` with a space-filling `method`. Each role is scored on its own, and all the
roles of the step are placed at the same time.
"""
spread(roles, method::PlacementMethod = Hybrid(); solver::PlacementSolver = ExchangeSearch()) =
    PlacementStep(_roles(roles), method, solver)

"""
    randomly(roles)

A step that places `roles` in random free wells.
"""
randomly(roles) = PlacementStep(_roles(roles), RandomFill(), ExchangeSearch())

"""
    ReplicatePolicy

Where the replicates of a run go.
"""
abstract type ReplicatePolicy end

"""
    SameBlock()

A run and its replicates stay in one block and share its controls.
"""
struct SameBlock <: ReplicatePolicy end

"""
    ReplicatePlates(; same_layout = true)

Each plate, with its controls, is made once per replicate. With `same_layout = false` every replicate
plate is placed separately.
"""
Base.@kwdef struct ReplicatePlates <: ReplicatePolicy
    same_layout::Bool = true
end

"""
    PlacementStrategy(; allowed, copied, steps, replicates = SameBlock())

How runs are put on plates.

- `allowed`: the wells that blocks may use.
- `copied`: the link roles whose target runs are copied onto each plate that needs them, such as
  `:positive`, `:negative` and `:blank`.
- `steps`: placement steps, applied in order. Runs that are not controls have the role `:sample`.
- `replicates`: a [`ReplicatePolicy`](@ref).
"""
struct PlacementStrategy
    allowed::BitMatrix
    copied::Vector{Symbol}
    steps::Vector{PlacementStep}
    replicates::ReplicatePolicy
    function PlacementStrategy(allowed, copied, steps, replicates)
        any(allowed) || throw(ArgumentError("allowed must have at least one well"))
        listed = reduce(vcat, (s.roles for s in steps); init = Symbol[])
        allunique(listed) || throw(ArgumentError("a role may appear in only one step"))
        return new(BitMatrix(allowed), _roles(copied), collect(PlacementStep, steps), replicates)
    end
end
PlacementStrategy(; allowed, copied = Symbol[], steps = [randomly(:sample)], replicates = SameBlock()) =
    PlacementStrategy(allowed, copied, steps, replicates)

"""
    inner_wells(rows, cols; margin = 1) -> BitMatrix

All wells except a border `margin` wells wide.
"""
function inner_wells(rows::Integer, cols::Integer; margin::Integer = 1)
    wells = falses(rows, cols)
    wells[1+margin:rows-margin, 1+margin:cols-margin] .= true
    return wells
end

"""
    controls_then_random(copied; method = Hybrid(), allowed = trues(8, 12), replicates = SameBlock())

The strategy that places the `copied` control roles with `method` and then fills the samples at random.
"""
controls_then_random(copied; method::PlacementMethod = Hybrid(), allowed = trues(8, 12),
    replicates::ReplicatePolicy = SameBlock(), solver::PlacementSolver = ExchangeSearch()) =
    PlacementStrategy(allowed, _roles(copied),
        [spread(copied, method; solver), randomly(:sample)], replicates)
