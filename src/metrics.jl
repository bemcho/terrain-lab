const D8 = ((-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1))

"""
Metrics over a sampled field. Everything here treats non-finite heights as holes
rather than numbers: they are counted, never propagated into a metric.
"""

"""Gradient magnitude in metres of rise per metre of run, per cell."""
function slope(f::Field)
    h = f.height
    rows, cols = size(h)
    s = f.spacing
    out = Matrix{Float32}(undef, rows, cols)
    for j in 1:cols, i in 1:rows
        if !isfinite(h[i, j])
            out[i, j] = NaN32
            continue
        end
        # One-sided at the borders, central inside: the same scheme the game's
        # own mesh sampler effectively follows at tile edges.
        dz = if rows == 1
            0.0
        elseif i == 1
            (h[i + 1, j] - h[i, j]) / s
        elseif i == rows
            (h[i, j] - h[i - 1, j]) / s
        else
            (h[i + 1, j] - h[i - 1, j]) / (2s)
        end
        dx = if cols == 1
            0.0
        elseif j == 1
            (h[i, j + 1] - h[i, j]) / s
        elseif j == cols
            (h[i, j] - h[i, j - 1]) / s
        else
            (h[i, j + 1] - h[i, j - 1]) / (2s)
        end
        out[i, j] = isfinite(dz) && isfinite(dx) ? hypot(Float32(dz), Float32(dx)) : NaN32
    end
    return out
end

"""
Cells draining into each cell, D8.

Every finite cell starts at 1 (itself). Cells are visited from high to low and
each one sends its accumulated area to its steepest lower neighbour. Flat ground
has no lower neighbour, so nothing moves and every cell stays at 1; that is a
legal answer, not a division by zero.
"""
function flow_accumulation(f::Field)
    h = f.height
    rows, cols = size(h)
    acc = ones(Float32, rows, cols)
    cells = Tuple{Int,Int}[]
    for j in 1:cols, i in 1:rows
        isfinite(h[i, j]) && push!(cells, (i, j))
    end
    sort!(cells; by = c -> -h[c[1], c[2]])
    for (i, j) in cells
        best = 0.0f0
        target = nothing
        for (di, dj) in D8
            ni, nj = i + di, j + dj
            (1 <= ni <= rows && 1 <= nj <= cols) || continue
            nh = h[ni, nj]
            isfinite(nh) || continue
            drop = h[i, j] - nh
            if drop > best
                best = drop
                target = (ni, nj)
            end
        end
        target === nothing || (acc[target[1], target[2]] += acc[i, j])
    end
    return acc
end

"""`(lo, hi, count)` buckets over the finite slopes of `f`."""
function slope_histogram(f::Field; bins::Int = 20)
    values = [v for v in slope(f) if isfinite(v)]
    isempty(values) && return Tuple{Float64,Float64,Int}[]
    lo, hi = extrema(values)
    if lo == hi
        # A single distinct value still fills `bins` buckets, so callers can index
        # the result uniformly; the count lands in the first bucket.
        return [(Float64(lo), Float64(lo), k == 1 ? length(values) : 0) for k in 1:bins]
    end
    step = (hi - lo) / bins
    counts = zeros(Int, bins)
    for v in values
        index = min(bins, floor(Int, (v - lo) / step) + 1)
        counts[index] += 1
    end
    return [(Float64(lo + (k - 1) * step), Float64(lo + k * step), counts[k]) for k in 1:bins]
end

"""Cells whose height or water depth is not a finite number."""
function nonfinite_count(f::Field)
    count(!isfinite, f.height) + count(!isfinite, f.water)
end
