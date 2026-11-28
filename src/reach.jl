"""
Where a mover can walk from a start cell at a grade limit, and how far.

The walk is an 8-neighbour flood fill: a step is allowed when the height change
over the step length stays within `grade`. Distance is path length in metres;
unreachable cells stay `Inf`.
"""
struct Reach
    mask::BitMatrix
    distance::Matrix{Float32}
    reached_cells::Int
    reachable_area::Float64
end

const D8STEPS = ((-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1))

"""
    reachable(f; start, grade = f.max_grade)

Flood fill the cells reachable on foot from `start` (row, column), where a step
is allowed while `|Δh| / step_length <= grade`. `grade` defaults to the value
carried by the dump, never to a number typed here.
"""
function reachable(f::Field; start::Tuple{Int,Int}, grade::Float64 = f.max_grade)
    rows, cols = size(f.height)
    mask = falses(rows, cols)
    distance = fill(Inf32, rows, cols)

    i0, j0 = start
    if !(1 <= i0 <= rows && 1 <= j0 <= cols) || !isfinite(f.height[i0, j0])
        return Reach(mask, distance, 0, 0.0)
    end

    mask[i0, j0] = true
    distance[i0, j0] = 0.0f0
    queue = [(i0, j0)]
    head = 1
    reached = 0

    while head <= length(queue)
        i, j = queue[head]
        head += 1
        reached += 1
        hi = f.height[i, j]
        for (di, dj) in D8STEPS
            ni, nj = i + di, j + dj
            (1 <= ni <= rows && 1 <= nj <= cols) || continue
            mask[ni, nj] && continue
            hn = f.height[ni, nj]
            isfinite(hn) || continue
            step = f.spacing * (di != 0 && dj != 0 ? sqrt(2.0) : 1.0)
            abs(hn - hi) / step <= grade || continue
            mask[ni, nj] = true
            distance[ni, nj] = distance[i, j] + Float32(step)
            push!(queue, (ni, nj))
        end
    end

    return Reach(mask, distance, reached, Float64(reached) * f.spacing^2)
end
