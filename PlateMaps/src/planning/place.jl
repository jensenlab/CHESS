# Placement of runs within one block.

"""
    BlockGeometry(cells)

The wells of a block with the distances between them. Methods see wells as indices `1:length(cells)`.
"""
struct BlockGeometry
    cells::Vector{CartesianIndex{2}}
    distance::Matrix{Float64}
    rows::Vector{Int}
    cols::Vector{Int}
end
function BlockGeometry(cells::Vector{CartesianIndex{2}})
    d = [hypot(a[1] - b[1], a[2] - b[2]) for a in cells, b in cells]
    rows = indexin([I[1] for I in cells], unique(I[1] for I in cells))
    cols = indexin([I[2] for I in cells], unique(I[2] for I in cells))
    return BlockGeometry(cells, d, Int.(rows), Int.(cols))
end

"""
    role_score(method, block::BlockGeometry, positions) -> NTuple{2,Float64}

The score of one role placed at `positions` (indices into `block.cells`). Lower is better, compared
first to second. Define this to add a [`PlacementMethod`](@ref).
"""
function role_score end

function role_score(::Coverage, block::BlockGeometry, positions)
    worst = total = 0.0
    @inbounds for x in eachindex(block.cells)
        near = Inf
        for p in positions
            near = min(near, block.distance[p, x])
        end
        worst = max(worst, near)
        total += near
    end
    return (worst, total)
end

function role_score(::Maximin, block::BlockGeometry, positions)
    length(positions) < 2 && return (0.0, 0.0)
    closest = Inf
    total = 0.0
    @inbounds for p in positions
        near = Inf
        for q in positions
            p == q || (near = min(near, block.distance[p, q]))
        end
        closest = min(closest, near)
        total += near
    end
    return (-closest, -total)
end

# Squared departure of the role's row and column counts from an even share.
function _imbalance(block::BlockGeometry, positions)
    total = 0.0
    n, k = length(block.cells), length(positions)
    for lines in (block.rows, block.cols)
        have = zeros(maximum(lines))
        for p in positions
            have[lines[p]] += 1
        end
        for line in lines
            have[line] -= k / n
        end
        total += sum(abs2, have)
    end
    return total
end

role_score(::LatinHypercube, block::BlockGeometry, positions) =
    (_imbalance(block, positions), role_score(Coverage(), block, positions)[2])

role_score(::MeanDistance, block::BlockGeometry, positions) = reverse(role_score(Coverage(), block, positions))

function role_score(m::Hybrid, block::BlockGeometry, positions)
    worst, total = role_score(Coverage(), block, positions)
    return (m.alpha * total / length(block.cells) + (1 - m.alpha) * _imbalance(block, positions), worst)
end

# Scoring a role after moving its `i`th run to `q`. `prepare` is called whenever the role changes, so
# that a method can answer `moved_score` without recomputing everything.
prepare(method, block, positions) = nothing
function moved_score(method, block, positions, ::Nothing, i, q)
    p = positions[i]
    positions[i] = q
    score = role_score(method, block, positions)
    positions[i] = p
    return score
end

# For coverage: each well's nearest run of the role, which run that is, and the next nearest distance.
function prepare(::Coverage, block, positions)
    n = length(block.cells)
    near, next, which = fill(Inf, n), fill(Inf, n), zeros(Int, n)
    @inbounds for p in positions, x in 1:n
        d = block.distance[x, p]
        if d < near[x]
            next[x], near[x], which[x] = near[x], d, p
        elseif d < next[x]
            next[x] = d
        end
    end
    return (; near, next, which)
end
function moved_score(::Coverage, block, positions, cache, i, q)
    p = positions[i]
    worst = total = 0.0
    @inbounds for x in eachindex(cache.near)
        d = min(cache.which[x] == p ? cache.next[x] : cache.near[x], block.distance[x, q])
        worst = max(worst, d)
        total += d
    end
    return (worst, total)
end

# For the balance methods: coverage's cache for the average distance, and each row's and column's
# departure from an even share.
function _balance_cache(block, positions)
    k, n = length(positions), length(block.cells)
    haverow, havecol = zeros(maximum(block.rows)), zeros(maximum(block.cols))
    for p in positions
        haverow[block.rows[p]] += 1
        havecol[block.cols[p]] += 1
    end
    for x in 1:n # an even share for every well of the line, as `_imbalance` counts it
        haverow[block.rows[x]] -= k / n
        havecol[block.cols[x]] -= k / n
    end
    return (; cover = prepare(Coverage(), block, positions), haverow, havecol,
        imbalance = _imbalance(block, positions))
end

# The imbalance after moving a run from line `a` to line `b`.
_moved_lines(have, a, b) = a == b ? 0.0 : 2 * (have[b] - have[a]) + 2

function _moved_balance(block, positions, cache, i, q)
    p = positions[i]
    imbalance = cache.imbalance + _moved_lines(cache.haverow, block.rows[p], block.rows[q]) +
        _moved_lines(cache.havecol, block.cols[p], block.cols[q])
    worst, total = moved_score(Coverage(), block, positions, cache.cover, i, q)
    return imbalance, worst, total
end

prepare(::MeanDistance, block, positions) = prepare(Coverage(), block, positions)
moved_score(::MeanDistance, block, positions, cache, i, q) =
    reverse(moved_score(Coverage(), block, positions, cache, i, q))

prepare(::LatinHypercube, block, positions) = _balance_cache(block, positions)
function moved_score(::LatinHypercube, block, positions, cache, i, q)
    imbalance, _, total = _moved_balance(block, positions, cache, i, q)
    return (imbalance, total)
end

prepare(::Hybrid, block, positions) = _balance_cache(block, positions)
function moved_score(m::Hybrid, block, positions, cache, i, q)
    imbalance, worst, total = _moved_balance(block, positions, cache, i, q)
    return (m.alpha * total / length(block.cells) + (1 - m.alpha) * imbalance, worst)
end

_better(a, b) = a[1] < b[1] - 1e-9 || (a[1] <= b[1] + 1e-9 && a[2] < b[2] - 1e-9)

# Positions for each role, `counts[r]` of them, among `free`.
function _exchange(method, block, free, counts, solver::ExchangeSearch, rng)
    owner = zeros(Int, length(block.cells)) # 0 = free
    best, bestscore, stale = nothing, (Inf, Inf), 0
    for _ in 1:solver.restarts
        order = shuffle(rng, free)
        positions = Vector{Vector{Int}}(undef, length(counts))
        at = 0
        for (r, k) in enumerate(counts)
            positions[r] = order[at+1:at+k]
            at += k
        end
        fill!(owner, 0)
        for r in eachindex(positions), p in positions[r]
            owner[p] = r
        end
        scores = [role_score(method, block, p) for p in positions]
        caches = [prepare(method, block, p) for p in positions]
        total = (sum(first, scores), sum(last, scores))
        improved = true
        while improved
            improved = false
            for r in shuffle(rng, 1:length(counts)), i in 1:counts[r]
                p = positions[r][i]
                move, movescore = 0, total
                for q in free
                    s = owner[q]
                    s == r && continue
                    new_r = moved_score(method, block, positions[r], caches[r], i, q)
                    new_total = (total[1] - scores[r][1] + new_r[1], total[2] - scores[r][2] + new_r[2])
                    if s != 0 # the two roles trade wells
                        j = findfirst(==(q), positions[s])
                        new_s = moved_score(method, block, positions[s], caches[s], j, p)
                        new_total = (new_total[1] - scores[s][1] + new_s[1], new_total[2] - scores[s][2] + new_s[2])
                    end
                    _better(new_total, movescore) && ((move, movescore) = (q, new_total))
                end
                move == 0 && continue
                s = owner[move]
                s != 0 && (positions[s][findfirst(==(move), positions[s])] = p)
                positions[r][i] = move
                owner[move], owner[p] = r, s
                for t in (r, s)
                    t == 0 && continue
                    scores[t] = role_score(method, block, positions[t])
                    caches[t] = prepare(method, block, positions[t])
                end
                total = movescore
                improved = true
            end
        end
        if _better(total, bestscore)
            best, bestscore, stale = deepcopy(positions), total, 0
        else
            stale += 1
            stale >= solver.patience && break
        end
    end
    return best
end

# Coverage as an integer program: smallest worst distance for each role, then smallest total.
function _solve_coverage(block, free, counts, solver::IntegerProgram; minimize_worst = true)
    model = _optimizer()
    JuMP.set_time_limit_sec(model, solver.time_limit)
    n, R = length(block.cells), length(counts)
    d = block.distance
    JuMP.@variable(model, at[free, 1:R], Bin)
    JuMP.@variable(model, serve[free, 1:n, 1:R] >= 0)
    JuMP.@variable(model, worst[1:R] >= 0)
    JuMP.@constraint(model, [r = 1:R], sum(at[p, r] for p in free) == counts[r])
    JuMP.@constraint(model, [p in free], sum(at[p, r] for r in 1:R) <= 1)
    JuMP.@constraint(model, [x = 1:n, r = 1:R], sum(serve[p, x, r] for p in free) == 1)
    JuMP.@constraint(model, [p in free, x = 1:n, r = 1:R], serve[p, x, r] <= at[p, r])
    JuMP.@constraint(model, [x = 1:n, r = 1:R], worst[r] >= sum(d[p, x] * serve[p, x, r] for p in free))
    weight = sum(d) + 1
    JuMP.@objective(model, Min, (minimize_worst ? weight : 0) * sum(worst) + sum(d[p, x] * serve[p, x, r] for p in free, x in 1:n, r in 1:R))
    JuMP.optimize!(model)
    JuMP.has_values(model) || throw(PlacementError("the integer program found no placement within its time limit"))
    return [[p for p in free if JuMP.value(at[p, r]) > 0.5] for r in 1:R]
end

_solve(method, block, free, counts, solver::ExchangeSearch, rng) = _exchange(method, block, free, counts, solver, rng)
_solve(::Coverage, block, free, counts, solver::IntegerProgram, rng) = _solve_coverage(block, free, counts, solver)
_solve(::MeanDistance, block, free, counts, solver::IntegerProgram, rng) =
    _solve_coverage(block, free, counts, solver; minimize_worst = false)
_solve(method, block, free, counts, ::IntegerProgram, rng) =
    throw(ArgumentError("IntegerProgram supports Coverage and MeanDistance only, not $(typeof(method))"))

# The role of each well of a block, given how many wells each role needs.
function _place_roles(cells, demand::Dict{Symbol,Int}, steps, rng)
    block = BlockGeometry(cells)
    assigned = Vector{Union{Missing,Symbol}}(missing, length(cells))
    covered = Set{Symbol}()
    for step in steps
        roles = [r for r in step.roles if get(demand, r, 0) > 0]
        isempty(roles) && continue
        free = findall(ismissing, assigned)
        counts = [demand[r] for r in roles]
        if step.method isa RandomFill
            positions = shuffle(rng, free)
            at = 0
            for (r, k) in zip(roles, counts)
                assigned[positions[at+1:at+k]] .= r
                at += k
            end
        else
            for (r, ps) in zip(roles, _solve(step.method, block, free, counts, step.solver, rng))
                assigned[ps] .= r
            end
        end
        union!(covered, roles)
    end
    left = [r for (r, k) in demand if k > 0 && !(r in covered)]
    isempty(left) || throw(ArgumentError("no placement step covers the role(s) $(sort(left))"))
    return assigned
end
