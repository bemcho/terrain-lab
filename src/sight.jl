"""
Line of sight over the sampled field.

World coordinates are metres: `x` runs along columns, `y` along rows, both
starting at `f.origin`. Heights are sampled bilinearly, so a sightline does not
depend on landing exactly on a cell centre.
"""

# Numerical clearance a ridge must rise above the eye-to-target line to count as
# blocking. This is an epsilon against float noise, not a world threshold.
const SIGHT_EPS = 0.01

"""World `(x, y)` of the centre of cell `(row, col)`."""
function cell_center(f::Field, cell::Tuple{Int,Int})
    (f.origin[1] + (cell[2] - 1) * f.spacing, f.origin[2] + (cell[1] - 1) * f.spacing)
end

"""Bilinear height at world `(x, y)`, or `NaN` where a corner is a hole."""
function terrain_at(f::Field, x::Float64, y::Float64)
    rows, cols = size(f.height)
    fx = clamp((x - f.origin[1]) / f.spacing + 1.0, 1.0, Float64(cols))
    fy = clamp((y - f.origin[2]) / f.spacing + 1.0, 1.0, Float64(rows))
    j0 = min(floor(Int, fx), max(cols - 1, 1)); j1 = min(j0 + 1, cols)
    i0 = min(floor(Int, fy), max(rows - 1, 1)); i1 = min(i0 + 1, rows)
    tx = fx - j0
    ty = fy - i0
    h00, h01 = f.height[i0, j0], f.height[i0, j1]
    h10, h11 = f.height[i1, j0], f.height[i1, j1]
    (isfinite(h00) && isfinite(h01) && isfinite(h10) && isfinite(h11)) || return NaN
    top = h00 * (1 - tx) + h01 * tx
    bottom = h10 * (1 - tx) + h11 * tx
    return Float64(top * (1 - ty) + bottom * ty)
end

"""
    sightline(f, from, to; eye_height = 1.7)

`true` when the straight line from an eye `eye_height` above the ground at
`from` to the ground at `to` clears the terrain. Samples the line every half
cell; a hole in the data does not block.
"""
function sightline(f::Field, from::Tuple{Float64,Float64}, to::Tuple{Float64,Float64};
                   eye_height::Float64 = 1.7)
    distance = hypot(to[1] - from[1], to[2] - from[2])
    distance <= 0 && return true
    h_from = terrain_at(f, from[1], from[2])
    h_to = terrain_at(f, to[1], to[2])
    (isfinite(h_from) && isfinite(h_to)) || return true
    eye = h_from + eye_height
    steps = max(1, ceil(Int, distance / (f.spacing / 2)))
    for k in 1:(steps - 1)
        t = k / steps
        x = from[1] + t * (to[1] - from[1])
        y = from[2] + t * (to[2] - from[2])
        terrain = terrain_at(f, x, y)
        isfinite(terrain) || continue
        line = eye + t * (h_to - eye)
        terrain > line + SIGHT_EPS && return false
    end
    return true
end

"""
    visible_fraction(f, from; eye_height = 1.7, samples = 2000)

Share of `samples` points on a regular grid across the field that `from` sees.
"""
function visible_fraction(f::Field, from::Tuple{Float64,Float64};
                          eye_height::Float64 = 1.7, samples::Int = 2000)
    rows, cols = size(f.height)
    n = max(1, round(Int, sqrt(samples)))
    xs = range(f.origin[1], f.origin[1] + f.spacing * (cols - 1); length = n)
    ys = range(f.origin[2], f.origin[2] + f.spacing * (rows - 1); length = n)
    total = 0
    seen = 0
    for y in ys, x in xs
        total += 1
        seen += sightline(f, from, (Float64(x), Float64(y)); eye_height = eye_height) ? 1 : 0
    end
    return total == 0 ? 0.0 : seen / total
end
