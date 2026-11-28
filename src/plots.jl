"""
Whole-field PNGs for human judgement, drawn with CairoMakie (CPU, no GPU).
"""

import CairoMakie

"""Distance field with unreachable cells drawn as gaps instead of `Inf`."""
function _finite_distance(f::Field; start::Tuple{Int,Int} = (1, 1))
    reach = reachable(f; start = start)
    distance = Matrix{Float32}(reach.distance)
    distance[.!isfinite.(distance)] .= NaN32
    return distance
end

"""Visibility map from the start cell, capped at 128 samples a side."""
function _sight_map(f::Field; start::Tuple{Int,Int} = (1, 1))
    rows, cols = size(f.height)
    nrows = min(128, rows)
    ncols = min(128, cols)
    from = cell_center(f, start)
    xs = range(f.origin[1], f.origin[1] + f.spacing * (cols - 1); length = ncols)
    ys = range(f.origin[2], f.origin[2] + f.spacing * (rows - 1); length = nrows)
    map = Matrix{Float32}(undef, nrows, ncols)
    for i in 1:nrows, j in 1:ncols
        map[i, j] = sightline(f, from, (xs[j], ys[i])) ? 1.0f0 : 0.0f0
    end
    return map
end

"""
    write_plots(f, out_dir; start = (1, 1)) -> Vector{String}

Write `slope.png`, `drainage.png`, `reach.png` and `sight.png` under `out_dir`,
each a heatmap with a colour bar, and return their paths in that order.
"""
function write_plots(f::Field, out_dir::AbstractString; start::Tuple{Int,Int} = (1, 1))
    mkpath(out_dir)
    layers = (
        ("slope.png", "slope (rise / run)", slope(f)),
        ("drainage.png", "drainage (cells drained)", flow_accumulation(f)),
        ("reach.png", "reachable distance (m)", _finite_distance(f; start = start)),
        ("sight.png", "visible from start", _sight_map(f; start = start)),
    )
    files = String[]
    for (name, title, grid) in layers
        fig = CairoMakie.Figure()
        ax = CairoMakie.Axis(fig[1, 1]; title = title, aspect = CairoMakie.DataAspect())
        heatmap = CairoMakie.heatmap!(ax, grid; colormap = :viridis, nan_color = :gray90)
        CairoMakie.Colorbar(fig[1, 2], heatmap)
        path = joinpath(out_dir, name)
        CairoMakie.save(path, fig)
        push!(files, path)
    end
    return files
end
