"""
Who can see what: one observer's view, and the union over a list of them.

This is the question the gun coverage, the fog-of-war reveal and the crater set
piece all reduce to: from a height above this ground, which cells are in sight?
A viewshed answers it for a whole grid at once; `coverage` unions several, which
is what "twelve masts cover the Zone" actually means.
"""

"""An observer: world `(x, z)` and an eye height above the ground there."""
struct Observer
    x::Float64
    z::Float64
    height::Float64
end

Observer(x::Real, z::Real) = Observer(Float64(x), Float64(z), 1.7)

"""A sampled viewshed: which cells are visible, and where the grid sits in metres."""
struct SightGrid
    visible::Matrix{Bool}
    xs::Vector{Float64}
    ys::Vector{Float64}
end

Base.size(grid::SightGrid) = size(grid.visible)
Base.getindex(grid::SightGrid, i::Int, j::Int) = grid.visible[i, j]
Base.all(grid::SightGrid) = all(grid.visible)

"""
    viewshed(f, observer; eye_height = nothing, max_samples = 256) -> SightGrid

Every cell of a uniform sample of `f` that `observer` can see, at
`eye_height` (defaulting to the observer's own height) above the ground.

The grid is subsampled to at most `max_samples` a side: a 1721² field is 3 M
sightline tests per observer, and coverage questions do not need cell accuracy.
"""
function viewshed(f::Field, observer; eye_height = nothing, max_samples::Int = 256)
    rows, cols = cellcount(f)
    nrows = min(max_samples, rows)
    ncols = min(max_samples, cols)
    xs = collect(range(f.origin[1], f.origin[1] + f.spacing * (cols - 1); length = ncols))
    ys = collect(range(f.origin[2], f.origin[2] + f.spacing * (rows - 1); length = nrows))
    eye = eye_height === nothing ? observer.height : eye_height
    from = (observer.x, observer.z)
    visible = Matrix{Bool}(undef, nrows, ncols)
    for i in 1:nrows, j in 1:ncols
        visible[i, j] = sightline(f, from, (xs[j], ys[i]); eye_height = eye)
    end
    return SightGrid(visible, xs, ys)
end

"""
    viewsheds(f, observers; kwargs...) -> Vector{SightGrid}

One viewshed per observer, spread over `Threads.nthreads()`.

Each observer is independent and the results are placed by index, so the answer
is identical to mapping `viewshed` over the list — twelve observers at 256
samples a side take about 19 s on one thread and under 3 s on twelve.
"""
function viewsheds(f::Field, observers::AbstractVector; kwargs...)
    grids = Vector{SightGrid}(undef, length(observers))
    Threads.@threads for index in eachindex(observers)
        grids[index] = viewshed(f, observers[index]; kwargs...)
    end
    return grids
end

"""A bare `(x, z)` is an observer at the default eye height."""
viewshed(f::Field, observer::Tuple{<:Real,<:Real}; kwargs...) =
    viewshed(f, Observer(observer...); kwargs...)

"""
    coverage(grids) -> Union{SightGrid,Nothing}

The union of several viewsheds, in the grid of the first; `nothing` when the list
is empty. Grids are OR-ed cell by cell, so two observers on different samples
only combine where they line up.
"""
function coverage(grids::Vector{SightGrid})
    isempty(grids) && return nothing
    first_grid = grids[1]
    union = copy(first_grid.visible)
    for grid in grids[2:end]
        size(grid.visible) == size(union) || continue
        union .|= grid.visible
    end
    return SightGrid(union, first_grid.xs, first_grid.ys)
end

"""
    load_observers(path) -> Vector{Observer}

Read `x, z[, eye height]` per line, `#` starting a comment. A line without a
height takes the 1.7 m eye the game's stalker has.
"""
function load_observers(path::AbstractString)
    observers = Observer[]
    isfile(path) || return observers
    for line in eachline(path)
        text = strip(line)
        (isempty(text) || startswith(text, '#')) && continue
        parts = strip.(split(text, ','))
        length(parts) < 2 && continue
        x = tryparse(Float64, parts[1])
        z = tryparse(Float64, parts[2])
        (x === nothing || z === nothing) && continue
        height = length(parts) >= 3 ? something(tryparse(Float64, parts[3]), 1.7) : 1.7
        push!(observers, Observer(x, z, height))
    end
    return observers
end

"""Fraction of a grid's cells that are visible."""
visible_fraction(grid::SightGrid) = isempty(grid.visible) ? 0.0 : count(grid.visible) / length(grid.visible)
