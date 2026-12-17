# Compact blocks. A block of `n` wells is a run of full columns, possibly ending in a partial one, which
# is contiguous, has no holes and has a perimeter of 2(width + height).

# (height, width) choices for `n` wells on a `R` by `C` plate, most compact first. Among equal
# perimeters the fuller rectangle comes first, then the wider one.
function _box_shapes(n, R, C)
    shapes = Tuple{Int,Int}[]
    for h in 1:R
        w = cld(n, h)
        w <= C && h <= n && push!(shapes, (h, w))
    end
    sort!(shapes; by = ((h, w),) -> (h + w, h * w - n, h > w, h))
    return shapes
end

function _box_cells(n, h, w, r0, c0)
    cells = CartesianIndex{2}[]
    for c in 0:w-1, r in 0:h-1
        length(cells) == n && break
        push!(cells, CartesianIndex(r0 + r, c0 + c))
    end
    return cells
end

_neighbors(I) = (I + CartesianIndex(1, 0), I - CartesianIndex(1, 0), I + CartesianIndex(0, 1), I - CartesianIndex(0, 1))

# Put blocks (largest first) at the first free position, column by column. With `gap`, a block may not
# touch another block. `extra` allows shapes less compact than the best by that much, and `prefer`
# chooses which of the permitted shapes is tried first.
function _pack_boxes(sizes, allowed, gap, extra, prefer)
    R, C = size(allowed)
    free = copy(allowed)
    placed = [CartesianIndex{2}[] for _ in sizes]
    for b in sortperm(sizes; rev = true)
        shapes = _box_shapes(sizes[b], R, C)
        isempty(shapes) && return nothing
        best = sum(shapes[1])
        filter!(shape -> sum(shape) <= best + extra, shapes)
        prefer === :compact || sort!(shapes; by = shape -> prefer === :tall ? -shape[1] : -shape[2])
        found = false
        for (h, w) in shapes
            found && break
            for c0 in 1:C-w+1, r0 in 1:R-h+1
                cells = _box_cells(sizes[b], h, w, r0, c0)
                all(I -> free[I], cells) || continue
                placed[b] = cells
                found = true
                break
            end
        end
        found || return nothing
        for I in placed[b]
            free[I] = false
            gap || continue
            for J in _neighbors(I)
                checkbounds(Bool, free, J) && (free[J] = false)
            end
        end
    end
    return placed
end

function _is_connected(cells)
    remaining = Set(cells)
    stack = [pop!(remaining)]
    while !isempty(stack)
        for J in _neighbors(pop!(stack))
            J in remaining && (delete!(remaining, J); push!(stack, J))
        end
    end
    return isempty(remaining)
end

# Consecutive runs of a down-and-up column order. Used when the blocks cannot be packed as boxes.
function _pack_snake(sizes, allowed)
    R, C = size(allowed)
    order = CartesianIndex{2}[]
    for c in 1:C
        rows = isodd(c) ? (1:R) : (R:-1:1)
        append!(order, (CartesianIndex(r, c) for r in rows if allowed[r, c]))
    end
    at = 0
    placed = map(sizes) do n
        cells = order[at+1:at+n]
        at += n
        cells
    end
    all(_is_connected, placed) || throw(PlacementError(
        "blocks of sizes $(sizes) cannot each be kept contiguous within the allowed wells"))
    return placed
end

# Shift the whole set of blocks so that its center is as close as possible to that of the allowed wells.
function _center(placed, allowed)
    R, C = size(allowed)
    mean(cells, d) = sum(I -> I[d], cells) / length(cells)
    target = findall(allowed)
    used = reduce(vcat, placed)
    best, bestscore = CartesianIndex(0, 0), Inf
    for dr in -R:R, dc in -C:C
        shift = CartesianIndex(dr, dc)
        all(I -> checkbounds(Bool, allowed, I + shift) && allowed[I+shift], used) || continue
        score = (mean(used, 1) + dr - mean(target, 1))^2 + (mean(used, 2) + dc - mean(target, 2))^2
        score < bestscore - 1e-9 && ((best, bestscore) = (shift, score))
    end
    return [cells .+ Ref(best) for cells in placed]
end

"""
    block_wells(sizes, allowed) -> Vector{Vector{CartesianIndex{2}}}

Wells for one block of each size: compact, contiguous, centered as a set within `allowed`, and apart
from each other when spare wells permit.
"""
function block_wells(sizes::AbstractVector{<:Integer}, allowed::AbstractMatrix{Bool})
    sum(sizes) <= count(allowed) || throw(PlacementError("blocks need $(sum(sizes)) wells; $(count(allowed)) are allowed"))
    return _center(_arrange(sizes, allowed), allowed)
end

# Compactness comes before the gap, and boxes before the snake.
function _arrange(sizes, allowed)
    gaps = length(sizes) > 1 ? (true, false) : (false,)
    for extra in 0:2, gap in gaps, prefer in (:compact, :tall, :wide)
        placed = _pack_boxes(sizes, allowed, gap, extra, prefer)
        placed === nothing || return placed
    end
    return _pack_snake(sizes, allowed)
end
