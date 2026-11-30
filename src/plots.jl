"""
Whole-field PNGs for human judgement, drawn with CairoMakie (CPU, no GPU).

This file is **not** included at module load: it imports `CairoMakie`, which costs
seconds of load time. `TerrainLab.ensure_plots()` includes it on first use, and
callers reach the plotting functions through `Base.invokelatest` so the methods
defined here are visible in the frame that asked for them.
"""

import CairoMakie

"""
    heatmap_matrix(grid) -> Matrix

The grid as Makie wants it, so world x runs across and world z up.

A `Field` grid is `rows × cols` (row = +z north, column = +x east), but Makie draws
`m[i, j]` at `x = i`, `y = j`: its **first** index is the horizontal axis. Passing
the grid straight to `heatmap!` therefore put the rows on x and the columns on y —
the map came out rotated and mirrored against the game's own map.
"""
heatmap_matrix(grid::AbstractMatrix) = permutedims(grid)

"""
    world_axes(f) -> (xs, ys)

Cell centres in metres: `xs` along +x from `origin[1]`, `ys` along +z from
`origin[2]` — the axes a reader can check against the game's map.
"""
function world_axes(f::Field)
    rows, cols = cellcount(f)
    xs = f.origin[1] .+ f.spacing .* (0:(cols - 1))
    ys = f.origin[2] .+ f.spacing .* (0:(rows - 1))
    return xs, ys
end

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
    write_viewshed(seen::SightGrid, out_dir; name = "coverage.png") -> String

Draw a viewshed: grey where the ground is out of sight, yellow where it is seen.
"""
function write_viewshed(seen::SightGrid, out_dir::AbstractString; name::AbstractString = "coverage.png")
    mkpath(out_dir)
    figure = CairoMakie.Figure()
    axis = CairoMakie.Axis(figure[1, 1]; title = "seen from the observers",
                           aspect = CairoMakie.DataAspect(),
                           xlabel = "x (m, east)", ylabel = "z (m, north)")
    heatmap = CairoMakie.heatmap!(axis, seen.xs, seen.ys, heatmap_matrix(Float32.(seen.visible));
                                  colormap = [:gray85, :gold], colorrange = (0, 1))
    CairoMakie.Colorbar(figure[1, 2], heatmap; ticks = ([0, 1], ["out of sight", "seen"]))
    path = joinpath(out_dir, name)
    CairoMakie.save(path, figure)
    return path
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
    xs, ys = world_axes(f)
    for (name, title, grid) in layers
        fig = CairoMakie.Figure()
        ax = CairoMakie.Axis(fig[1, 1]; title = title, aspect = CairoMakie.DataAspect(),
                             xlabel = "x (m, east)", ylabel = "z (m, north)")
        heatmap = CairoMakie.heatmap!(ax, xs, ys, heatmap_matrix(grid);
                                      colormap = :viridis, nan_color = :gray90)
        CairoMakie.Colorbar(fig[1, 2], heatmap)
        path = joinpath(out_dir, name)
        CairoMakie.save(path, fig)
        push!(files, path)
    end
    return files
end

"""Path of a route as world `(x, z)` points, for drawing over a map."""
function _route_points(f::Field, route::AbstractVector)
    xs = [f.origin[1] + (j - 1) * f.spacing for (_, j) in route]
    ys = [f.origin[2] + (i - 1) * f.spacing for (i, _) in route]
    return xs, ys
end

"""
    write_approach(f, a::Approach, out_dir; name = "approach.png") -> String

The cost surface of `approach_cost`: dark where the target is cheap to reach,
pale where the walk is expensive, blank where there is no walk at all.
"""
function write_approach(f::Field, a::Approach, out_dir::AbstractString;
                        name::AbstractString = "approach.png")
    mkpath(out_dir)
    cost = Matrix{Float32}(a.cost)
    cost[.!isfinite.(cost)] .= NaN32
    x, z = cell_center(f, a.target)
    figure = CairoMakie.Figure()
    axis = CairoMakie.Axis(figure[1, 1]; title = "cost to reach ($(round(Int, x)), $(round(Int, z)))",
                           aspect = CairoMakie.DataAspect(),
                           xlabel = "x (m, east)", ylabel = "z (m, north)")
    xs, ys = world_axes(f)
    heatmap = CairoMakie.heatmap!(axis, xs, ys, heatmap_matrix(cost);
                                  colormap = :viridis, nan_color = :gray90)
    CairoMakie.Colorbar(figure[1, 2], heatmap; label = "cost (m)")
    path = joinpath(out_dir, name)
    CairoMakie.save(path, figure)
    return path
end

"""
    write_approaches(f, a::Approach, out_dir; name = "approaches.png") -> String

The corridors: ground coloured by the route it funnels into, that route drawn over
it, unclaimed ground left blank.
"""
function write_approaches(f::Field, a::Approach, out_dir::AbstractString;
                          name::AbstractString = "approaches.png")
    mkpath(out_dir)
    k = length(a.routes)
    basins = Matrix{Float64}(a.basin)
    basins[a.basin .== 0] .= NaN
    x, z = cell_center(f, a.target)
    figure = CairoMakie.Figure()
    axis = CairoMakie.Axis(figure[1, 1]; title = "approaches to ($(round(Int, x)), $(round(Int, z)))",
                           aspect = CairoMakie.DataAspect(),
                           xlabel = "x (m, east)", ylabel = "z (m, north)")
    xs, ys = world_axes(f)
    if k == 0
        CairoMakie.heatmap!(axis, xs, ys, heatmap_matrix(basins); colormap = :gray85)
    else
        palette = [:dodgerblue, :orange, :green, :purple, :red, :gold, :teal, :magenta]
        colours = [palette[mod1(index, length(palette))] for index in 1:k]
        heatmap = CairoMakie.heatmap!(axis, xs, ys, heatmap_matrix(basins);
                                      colormap = CairoMakie.cgrad(colours; categorical = true),
                                      colorrange = (0.5, k + 0.5), nan_color = :gray92)
        labels = ["route $index, from $(round(Int, a.routes[index].bearing))° " *
                  "($(round(Int, a.routes[index].length)) m)" for index in 1:k]
        CairoMakie.Colorbar(figure[1, 2], heatmap; ticks = (collect(1:k), labels))
        for (index, route) in enumerate(a.routes)
            route_xs, route_ys = _route_points(f, route.path)
            CairoMakie.lines!(axis, route_xs, route_ys; color = :black, linewidth = 2.0)
            CairoMakie.lines!(axis, route_xs, route_ys; color = colours[index], linewidth = 1.0)
        end
    end
    CairoMakie.scatter!(axis, [x], [z]; color = :red, marker = :star5, markersize = 16)
    path = joinpath(out_dir, name)
    CairoMakie.save(path, figure)
    return path
end
