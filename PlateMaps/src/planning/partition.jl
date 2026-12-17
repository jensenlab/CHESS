# Which runs go on which plate. This works on well counts only; wells are chosen later.

# A set of identical items of one block: each takes `width` wells and needs the controls `controls`.
struct ItemClass
    block::Int
    width::Int
    controls::Vector{Int}
    count::Int
end

# The solver of the integer programs. `set_optimizer!` replaces it.
const _default_optimizer = Ref{Any}(Gurobi.Optimizer)
const _GUROBI_ENV = Ref{Any}(nothing)

function _optimizer()
    if _default_optimizer[] === Gurobi.Optimizer
        # Starting a Gurobi environment is slow, so one is kept.
        _GUROBI_ENV[] === nothing && (_GUROBI_ENV[] = Gurobi.Env(Dict{String,Any}("OutputFlag" => 0)))
        model = JuMP.direct_model(Gurobi.Optimizer(_GUROBI_ENV[]))
    else
        model = JuMP.Model(_default_optimizer[])
    end
    JuMP.set_silent(model)
    return model
end

"""
    set_optimizer!(optimizer)

Solve the integer programs of [`plan_plates`](@ref) with `optimizer`, such as `HiGHS.Optimizer`,
instead of Gurobi.
"""
set_optimizer!(optimizer) = (_default_optimizer[] = optimizer)

_control_wells(controls, width) = sum(c -> width[c], controls; init = 0)

# Wells used by one plate holding `x[t]` items of each class.
function _load(x, classes, cwidth)
    needed = Set{Int}()
    total = 0
    for (t, k) in enumerate(x)
        k == 0 && continue
        total += k * classes[t].width
        union!(needed, classes[t].controls)
    end
    return total + _control_wells(needed, cwidth)
end

# First-fit decreasing with every block kept whole; `nothing` if a block exceeds a plate.
function _pack_whole(classes, cwidth, capacity, nblocks)
    whole = [[c.block == b ? c.count : 0 for c in classes] for b in 1:nblocks]
    sizes = [_load(x, classes, cwidth) for x in whole]
    any(>(capacity), sizes) && return nothing
    plates = Vector{Int}[]
    for b in sortperm(sizes; rev = true)
        i = findfirst(p -> _load(p .+ whole[b], classes, cwidth) <= capacity, plates)
        i === nothing ? push!(plates, copy(whole[b])) : (plates[i] .+= whole[b])
    end
    return plates
end

# First-fit item by item, splitting blocks wherever a plate fills up. An upper bound on the plate count.
function _pack_split(order, classes, cwidth, capacity)
    plates = Vector{Int}[]
    for c in order, _ in 1:c.count
        t = findfirst(==(c), classes)
        unit = [s == t ? 1 : 0 for s in eachindex(classes)]
        _load(unit, classes, cwidth) <= capacity || throw(PlacementError(
            "one run with its replicates and controls needs $(_load(unit, classes, cwidth)) wells, " *
            "but a plate has only $capacity allowed wells"))
        i = findfirst(p -> _load(p .+ unit, classes, cwidth) <= capacity, plates)
        i === nothing ? push!(plates, unit) : (plates[i] .+= unit)
    end
    return plates
end

# Exactly `N` plates, fewest block parts, then the most even parts. `nothing` if infeasible.
function _solve_partition(classes, cwidth, capacity, nblocks, N; time_limit = 30.0)
    model = _optimizer()
    JuMP.set_time_limit_sec(model, time_limit)
    T, K = length(classes), length(cwidth)
    in_block = [[t for t in 1:T if classes[t].block == b] for b in 1:nblocks]
    block_wells = [sum(classes[t].width * classes[t].count for t in in_block[b]) for b in 1:nblocks]

    JuMP.@variable(model, 0 <= x[t = 1:T, p = 1:N] <= classes[t].count, Int)
    JuMP.@variable(model, y[1:nblocks, 1:N], Bin)   # block b has a part on plate p
    JuMP.@variable(model, z[1:K, 1:N], Bin)         # control k is on plate p
    JuMP.@variable(model, hi[1:nblocks] >= 0)
    JuMP.@variable(model, lo[1:nblocks] >= 0)

    JuMP.@constraint(model, [t = 1:T], sum(x[t, :]) == classes[t].count)
    JuMP.@constraint(model, [t = 1:T, p = 1:N], x[t, p] <= classes[t].count * y[classes[t].block, p])
    for t in 1:T, k in classes[t].controls, p in 1:N
        JuMP.@constraint(model, x[t, p] <= classes[t].count * z[k, p])
    end
    load = [sum(classes[t].width * x[t, p] for t in 1:T) + sum(cwidth[k] * z[k, p] for k in 1:K; init = 0) for p in 1:N]
    JuMP.@constraint(model, [p = 1:N], load[p] <= capacity)
    JuMP.@constraint(model, [p = 1:N-1], load[p] >= load[p+1]) # plates are interchangeable
    for b in 1:nblocks, p in 1:N
        part = sum(classes[t].width * x[t, p] for t in in_block[b])
        JuMP.@constraint(model, hi[b] >= part)
        JuMP.@constraint(model, lo[b] <= part + block_wells[b] * (1 - y[b, p]))
    end
    weight = sum(block_wells) + 1
    JuMP.@objective(model, Min, weight * sum(y) + sum(hi .- lo))
    JuMP.optimize!(model)
    JuMP.has_values(model) || return nothing
    return [[round(Int, JuMP.value(x[t, p])) for t in 1:T] for p in 1:N]
end

"""
    _partition(classes, cwidth, capacity, nblocks) -> Vector{Vector{Int}}

The number of items of each class on each plate: fewest plates, then fewest split blocks, then even
parts. The integer program runs only when keeping every block whole cannot reach the lower bound.
"""
function _partition(classes, cwidth, capacity, nblocks)
    isempty(classes) && return Vector{Int}[]
    # Without controls a split costs nothing, so filling plates in turn is enough.
    isempty(cwidth) && return _pack_split(sort(classes; by = c -> -c.width), classes, cwidth, capacity)
    everything = [c.count for c in classes]
    lower = cld(_load(everything, classes, cwidth), capacity)
    whole = _pack_whole(classes, cwidth, capacity, nblocks)
    whole !== nothing && length(whole) == lower && return whole
    upper = whole === nothing ? _pack_split(classes, classes, cwidth, capacity) : whole
    for N in lower:length(upper)-(whole === nothing ? 0 : 1)
        found = _solve_partition(classes, cwidth, capacity, nblocks, N)
        found === nothing || return found
    end
    return upper
end
