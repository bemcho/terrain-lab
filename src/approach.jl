"""
Every distinct way a place can be approached, for level and chapter design.

The question a level designer asks about a target is not "can I walk there" but
"how many different ways in are there, and what does each cost". `reach.jl`
answers the first with a flood fill; this file answers the second with a Dijkstra
cost surface towards the target, a set of corridors that are kept apart from each
other, and a corridor assignment for the ground around them.
"""

"""
One approach corridor and what it costs to use.

`path` runs from its seed cell to the target. `bearing` is where the walk comes
from, in compass degrees around the target (0 = north/+z, 90 = east/+x), and
`distance` the straight-line metres from that seed. `separation` is the nearest
distance in metres to a corridor already accepted (`Inf` for the first) and
`shared` the metres of this path that lie within `keep_apart` of one.
"""
struct ApproachRoute
    path::Vector{Tuple{Int,Int}}
    length::Float64
    worst_grade::Float64
    road_share::Float64
    bearing::Float64
    distance::Float64
    separation::Float64
    shared::Float64
end

"""
A corridor the extraction threw away because it shadowed one already accepted.

`duplicate_of` is the index of the earlier corridor, `shared` the metres within
`keep_apart` of it and `length` this path's own length, so `shared / length` is
how much of it was the same way in.
"""
struct DuplicateApproach
    length::Float64
    shared::Float64
    duplicate_of::Int
end

"""
How near a candidate corridor comes to the corridors already accepted:
`separation` in metres to the nearest of them, `shared` the metres of the
candidate within `keep_apart` of one, and `nearest` that route's index.
"""
struct Clearance
    separation::Float64
    shared::Float64
    nearest::Int
end

"""
A target and the corridors that lead to it.

`cost[i, j]` is the cheapest walk in metres-of-cost from cell `(i, j)` to
`target`, `Inf` where no walk exists. `basin[i, j]` names the corridor (index
into `routes`) that cell funnels into, `0` where it funnels into none. `routes`
runs from a seed cell to `target`, cheapest first, and `duplicates` records what
the extraction rejected so the table holds only genuinely different ways in.
"""
struct Approach
    cost::Matrix{Float32}
    basin::Matrix{Int32}
    routes::Vector{ApproachRoute}
    duplicates::Vector{DuplicateApproach}
    target::Tuple{Int,Int}
    seed_mode::String
    seed_count::Int
    keep_apart::Float64
    requested_k::Int
end

"""The cell paths of an approach's corridors, for anything that only draws or labels them."""
route_paths(a::Approach) = [route.path for route in a.routes]

"""A corridor as its cell path, so a path and a record are interchangeable."""
_path(path::AbstractVector) = path
_path(route::ApproachRoute) = route.path

# A binary min-heap of (cost, cell) entries with lazy deletion: Dijkstra pushes an
# entry per improvement and skips the entries a later, cheaper push superseded.
# reach.jl's FIFO cannot be used here because the steps have different costs.
struct CostQueue
    cost::Vector{Float32}
    cell::Vector{Int32}
end

CostQueue() = CostQueue(Float32[], Int32[])

_qempty(queue::CostQueue) = isempty(queue.cost)

@inline _qbefore(queue::CostQueue, a::Int, b::Int) =
    (queue.cost[a], queue.cell[a]) < (queue.cost[b], queue.cell[b])

function _qpush!(queue::CostQueue, cost::Float32, cell::Int32)
    push!(queue.cost, cost)
    push!(queue.cell, cell)
    i = length(queue.cost)
    @inbounds while i > 1
        parent = i >> 1
        _qbefore(queue, i, parent) || break
        queue.cost[i], queue.cost[parent] = queue.cost[parent], queue.cost[i]
        queue.cell[i], queue.cell[parent] = queue.cell[parent], queue.cell[i]
        i = parent
    end
    return queue
end

function _qpop!(queue::CostQueue)
    cost = queue.cost[1]
    cell = queue.cell[1]
    last = length(queue.cost)
    queue.cost[1] = queue.cost[last]
    queue.cell[1] = queue.cell[last]
    pop!(queue.cost)
    pop!(queue.cell)
    i = 1
    n = length(queue.cost)
    @inbounds while true
        left = 2i
        right = left + 1
        smallest = i
        (left <= n && _qbefore(queue, left, smallest)) && (smallest = left)
        (right <= n && _qbefore(queue, right, smallest)) && (smallest = right)
        smallest == i && break
        queue.cost[i], queue.cost[smallest] = queue.cost[smallest], queue.cost[i]
        queue.cell[i], queue.cell[smallest] = queue.cell[smallest], queue.cell[i]
        i = smallest
    end
    return cost, cell
end

"""`grid` at a `(row, column)` cell, so a path can index a matrix by its cells."""
@inline _at(grid::AbstractMatrix, cell::Tuple{Int,Int}) = grid[cell[1], cell[2]]

"""Cells that can be stood on at all: finite height, water no deeper than `wade`."""
@inline _passable(f::Field, i::Int, j::Int, wade::Float64) =
    isfinite(f.height[i, j]) && !(f.water[i, j] > Float32(wade))

# 1 on flat ground, 5 at the grade limit. A steeper step is impassable, so the
# penalty never exceeds 5 and the clamp only guards a grade of zero.
@inline function _slope_penalty(slope::Float64, grade::Float64)
    ratio = slope / max(grade, 1e-9)
    return 1.0 + 4.0 * ratio * ratio
end

"""
    _step_cost(f, from, to, grade, wade, road_factor) -> Union{Float32,Nothing}

Cost of walking one 8-neighbour step, or `nothing` when the step is impassable:
too steep for `grade`, into water deeper than `wade`, or off the finite grid.

The road discount applies when either end of the step is a road cell, which keeps
the step cost symmetric: the cost surface is then a true shortest-path distance
and a search from the target and one from the seeds agree.
"""
function _step_cost(f::Field, from::Tuple{Int,Int}, to::Tuple{Int,Int},
                    grade::Float64, wade::Float64, road_factor::Float64)
    i, j = from
    ni, nj = to
    di = ni - i
    dj = nj - j
    (abs(di) <= 1 && abs(dj) <= 1 && (di != 0 || dj != 0)) || return nothing
    _passable(f, ni, nj, wade) || return nothing
    _passable(f, i, j, wade) || return nothing
    step = f.spacing * (di != 0 && dj != 0 ? sqrt(2.0) : 1.0)
    slope = abs(Float64(f.height[ni, nj]) - Float64(f.height[i, j])) / step
    slope <= grade || return nothing
    on_road = f.road[i, j] > 0 || f.road[ni, nj] > 0
    return Float32(step * _slope_penalty(slope, grade) * (on_road ? road_factor : 1.0))
end

"""
    _cost_surface(f, sources; grade, wade, road_factor, penalty = nothing,
                  closed = nothing)

8-neighbour Dijkstra from every `sources` cell at once: the cheapest cost of a
walk from any of them to each cell, `Inf` where none exists. `penalty[cell]`
metres are added for entering that cell, and `closed[cell]` cells cannot be
entered at all, which is how `top_approaches` makes the next search keep its
distance from the corridors it already has. Neither touches the ground itself.
"""
function _cost_surface(f::Field, sources; grade::Float64, wade::Float64,
                       road_factor::Float64,
                       penalty::Union{Nothing,Matrix{Float32}} = nothing,
                       closed::Union{Nothing,BitMatrix} = nothing)
    rows, cols = cellcount(f)
    cost = fill(Inf32, rows, cols)
    queue = CostQueue()
    for (i, j) in sources
        (1 <= i <= rows && 1 <= j <= cols) || continue
        _passable(f, i, j, wade) || continue
        closed !== nothing && closed[i, j] && continue
        cost[i, j] = 0.0f0
        _qpush!(queue, 0.0f0, Int32((j - 1) * rows + i))
    end

    while !_qempty(queue)
        d, packed = _qpop!(queue)
        j = Int((packed - 1) ÷ rows) + 1
        i = Int(packed - (j - 1) * rows)
        d > cost[i, j] && continue         # superseded by a later, cheaper entry
        for (di, dj) in D8STEPS
            ni, nj = i + di, j + dj
            (1 <= ni <= rows && 1 <= nj <= cols) || continue
            closed !== nothing && closed[ni, nj] && continue
            step = _step_cost(f, (i, j), (ni, nj), grade, wade, road_factor)
            step === nothing && continue
            w = penalty === nothing ? step : step + penalty[ni, nj]
            nd = d + w
            nd < cost[ni, nj] || continue
            cost[ni, nj] = nd
            _qpush!(queue, nd, Int32((nj - 1) * rows + ni))
        end
    end
    return cost
end

"""
    approach_cost(f; target, grade = f.max_grade, wade = 0.6, road_factor = 0.7)

The cheapest walk from every cell to `target` (row, column), in metres of cost:
`Inf` where the ground is unreachable.

A step is impassable when it climbs more than `grade` metres of rise per metre of
run, when the water there is deeper than `wade` metres, or when either cell's
height is not finite. A passable step costs its length times a slope penalty,
`1 + 4 (slope / grade)^2` (1 on the flat, 5 at the grade limit), times
`road_factor` when either end is a road cell.

The target itself costs 0; it costs `Inf` when the target cell is impassable.
"""
function approach_cost(f::Field; target::Tuple{Int,Int}, grade::Float64 = f.max_grade,
                       wade::Float64 = 0.6, road_factor::Float64 = 0.7)
    return _cost_surface(f, (target,); grade = grade, wade = wade, road_factor = road_factor)
end

"""The cell whose centre is nearest world `(x, z)`."""
function cell_at(f::Field, x::Real, z::Real)
    rows, cols = cellcount(f)
    j = clamp(round(Int, (Float64(x) - f.origin[1]) / f.spacing) + 1, 1, cols)
    i = clamp(round(Int, (Float64(z) - f.origin[2]) / f.spacing) + 1, 1, rows)
    return (i, j)
end

"""Every cell on the grid border, row-major: the default set of approach seeds."""
function _border_cells(f::Field)
    rows, cols = cellcount(f)
    cells = Tuple{Int,Int}[]
    for i in 1:rows, j in 1:cols
        (i == 1 || i == rows || j == 1 || j == cols) && push!(cells, (i, j))
    end
    return cells
end

"""
    ring_seeds(f, cost, target; radius = 600.0, step = 15.0) -> Vector{Tuple{Int,Int}}

Seed cells on a circle of `radius` metres around `target`, one every `step`
degrees, keeping only those on the grid and reachable from the target (`finite`
cost`).

This is closer to where a player comes from than the map border is: the cheapest
border cell is simply the nearest edge, whichever way the ground around the
target actually runs. Bearings run clockwise from north (+z), so the seeds come
back in compass order and every route can be named by the bearing it arrives on.
"""
function ring_seeds(f::Field, cost::Matrix{Float32}, target::Tuple{Int,Int};
                    radius::Float64 = 600.0, step::Float64 = 15.0)
    rows, cols = cellcount(f)
    x, z = cell_center(f, target)
    seeds = Tuple{Int,Int}[]
    for index in 0:(round(Int, 360.0 / step) - 1)
        radians = deg2rad(index * step)
        sx = x + radius * sin(radians)
        sz = z + radius * cos(radians)
        j = round(Int, (sx - f.origin[1]) / f.spacing) + 1
        i = round(Int, (sz - f.origin[2]) / f.spacing) + 1
        (1 <= i <= rows && 1 <= j <= cols) || continue
        isfinite(cost[i, j]) || continue
        push!(seeds, (i, j))
    end
    return seeds
end

"""Compass bearing in degrees from `target` to `cell`: 0 is north (+z), 90 east (+x)."""
function _bearing(f::Field, target::Tuple{Int,Int}, cell::Tuple{Int,Int})
    dx = (cell[2] - target[2]) * f.spacing
    dz = (cell[1] - target[1]) * f.spacing
    return mod(rad2deg(atan(dx, dz)), 360.0)
end

"""Straight-line metres between two cell centres."""
_straight_line(f::Field, a::Tuple{Int,Int}, b::Tuple{Int,Int}) =
    f.spacing * hypot(a[1] - b[1], a[2] - b[2])

"""Cells within `radius` metres of `cell`."""
function _near_cells(f::Field, cell::Tuple{Int,Int}, radius::Float64)
    rows, cols = cellcount(f)
    near = falses(rows, cols)
    span = ceil(Int, radius / f.spacing)
    ti, tj = cell
    for i in max(1, ti - span):min(rows, ti + span), j in max(1, tj - span):min(cols, tj + span)
        f.spacing * hypot(i - ti, j - tj) <= radius && (near[i, j] = true)
    end
    return near
end

# Fence off the ground within `radius` of a corridor for the next extraction only,
# leaving the mouth around the target open: every approach has to end there, so
# closing it too would leave nothing to find.
function _close_band!(closed::BitMatrix, f::Field, path::AbstractVector,
                      radius::Float64, mouth::BitMatrix)
    rows, cols = size(closed)
    span = ceil(Int, radius / f.spacing)
    for (i, j) in path
        for ni in max(1, i - span):min(rows, i + span),
            nj in max(1, j - span):min(cols, j + span)
            mouth[ni, nj] && continue
            f.spacing * hypot(ni - i, nj - j) <= radius && (closed[ni, nj] = true)
        end
    end
    return closed
end

"""
    clearance(f, path, routes; keep_apart = 80.0, mouth = nothing) -> Clearance

How near `path` comes to the corridors already accepted in `routes` (cell paths
or `ApproachRoute`s): the nearest cell-to-cell distance in metres, the metres of
`path` that lie within `keep_apart` of one of them, and the index of the route it
comes closest to.

Cells flagged in `mouth` are left out of the distance, because every corridor has
to end at the target and two approaches that share nothing else still meet there:
`top_approaches` passes the ground within `keep_apart` of the target.
"""
function clearance(f::Field, path::AbstractVector, routes::AbstractVector;
                   keep_apart::Float64 = 80.0, mouth::Union{Nothing,BitMatrix} = nothing)
    separation = Inf
    nearest = 0
    inside = falses(length(path))
    for (index, route) in enumerate(routes)
        other = _path(route)
        isempty(other) && continue
        nearest_here = Inf
        for (n, cell) in enumerate(path)
            for (oi, oj) in other
                distance = f.spacing * hypot(cell[1] - oi, cell[2] - oj)
                distance <= keep_apart && (inside[n] = true)
                shared_mouth = mouth !== nothing &&
                               (mouth[cell[1], cell[2]] || mouth[oi, oj])
                shared_mouth || (distance < nearest_here && (nearest_here = distance))
            end
        end
        if nearest_here < separation
            separation = nearest_here
            nearest = index
        end
    end
    shared = 0.0
    for n in 2:length(path)
        (inside[n] || inside[n - 1]) && (shared += _step_length(f, path[n - 1], path[n]))
    end
    return Clearance(separation, shared, nearest)
end

"""
    duplicate_route(f, path, near::Clearance) -> Bool

The duplicate rule: a candidate is the corridor already accepted when it stays
within `keep_apart` of it for more than half its own length. A corridor that
shares only the last metres before the target is a way in of its own.
"""
duplicate_route(f::Field, path::AbstractVector, near::Clearance) =
    near.nearest > 0 && near.shared > 0.5 * route_length(f, path)

"""The target a cost surface was built from: its single cell that costs nothing."""
function _target_of(cost::Matrix{Float32})
    for j in axes(cost, 2), i in axes(cost, 1)
        cost[i, j] == 0.0f0 && return (i, j)
    end
    throw(ArgumentError("cost surface has no zero-cost cell, so it has no target"))
end

"""
    top_approaches(f, cost; target, k = 5, spread = 40.0, keep_apart = 80.0,
                   seeds = nothing, ...) -> (routes, duplicates)

Up to `k` genuinely different approach corridors, cheapest first, each a cell path
from a seed cell to the target, plus the corridors it rejected as duplicates.

The first corridor is the cheapest walk in from any seed. Each following corridor
is searched on the same geometry with two differences: `spread` metres of extra
cost are charged for every cell an earlier corridor uses, and the ground within
`keep_apart` metres of one is closed to that search altogether. Closing the band
is what separates corridors; the cost surface itself is never modified, and the
mouth within `keep_apart` of the target stays open, because every approach ends
there.

A candidate that still spends more than half its length within `keep_apart` of an
earlier corridor is not a second way in. It is reported in `duplicates` against
the corridor it shadows, fenced off like the others, and the search tries again,
up to `3k` extractions in all. So `length(routes)` can be less than `k`: a map
with one way in says so instead of counting the same corridor twice.

`seeds` defaults to every cell on the grid border. Pass `ring_seeds` or the cells
you care about (an origins file) to ask how a target is approached from where
players actually arrive. Returns empty vectors, with a warning, when no seed
reaches the target. `grade`, `wade` and `road_factor` must match the ones `cost`
was built with, because every corridor is re-searched on the same geometry.
"""
function top_approaches(f::Field, cost::Matrix{Float32}; target::Tuple{Int,Int} = _target_of(cost),
                        k::Int = 5, spread::Float64 = 40.0, keep_apart::Float64 = 80.0,
                        seeds = nothing, grade::Float64 = f.max_grade,
                        wade::Float64 = 0.6, road_factor::Float64 = 0.7)
    rows, cols = cellcount(f)
    size(cost) == (rows, cols) ||
        throw(DimensionMismatch("cost is $(size(cost)), but the field is $(rows)×$(cols)"))
    sources = seeds === nothing ? _border_cells(f) : collect(seeds)

    penalty = zeros(Float32, rows, cols)
    closed = falses(rows, cols)
    mouth = _near_cells(f, target, keep_apart)
    routes = ApproachRoute[]
    duplicates = DuplicateApproach[]
    seen = Set{Vector{Tuple{Int,Int}}}()
    for _ in 1:(3 * max(k, 1))
        length(routes) >= k && break
        surface = _cost_surface(f, sources; grade = grade, wade = wade,
                                road_factor = road_factor, penalty = penalty, closed = closed)
        isfinite(_at(surface, target)) || break
        path = _walk_back(f, surface, target, penalty, grade, wade, road_factor)
        isempty(path) && break
        path in seen && break           # the same walk again: nothing new to find
        push!(seen, path)
        near = clearance(f, path, routes; keep_apart = keep_apart, mouth = mouth)
        if duplicate_route(f, path, near)
            push!(duplicates, DuplicateApproach(route_length(f, path), near.shared, near.nearest))
        else
            push!(routes, _describe(f, target, path, near))
        end
        # A rejected corridor is fenced off too, or the next search walks it again.
        _close_band!(closed, f, path, keep_apart, mouth)
        for (i, j) in path
            penalty[i, j] += Float32(spread)
        end
    end

    isempty(routes) && @warn "no approach: the target is not reachable from any seed cell"
    return routes, duplicates
end

"""One corridor, measured: length, worst grade, road share, where it comes from and how clear of the others it is."""
function _describe(f::Field, target::Tuple{Int,Int}, path::AbstractVector, near::Clearance)
    seed = path[1]
    return ApproachRoute(
        collect(path), route_length(f, path), route_worst_grade(f, path),
        route_road_share(f, path), _bearing(f, target, seed),
        _straight_line(f, target, seed), near.separation, near.shared,
    )
end

# Follow one corridor from the target back to the seed it came from, always
# taking the neighbour the search relaxed last. Ties go to the neighbour found
# first in D8STEPS order, so two runs give the same path.
function _walk_back(f::Field, surface::Matrix{Float32}, target::Tuple{Int,Int},
                    penalty::Matrix{Float32}, grade::Float64, wade::Float64,
                    road_factor::Float64)
    rows, cols = size(surface)
    route = Tuple{Int,Int}[target]
    cell = target
    while _at(surface, cell) > 0.0f0
        i, j = cell
        best = Inf32
        step_to = nothing
        for (di, dj) in D8STEPS
            ni, nj = i + di, j + dj
            (1 <= ni <= rows && 1 <= nj <= cols) || continue
            isfinite(surface[ni, nj]) || continue
            step = _step_cost(f, (ni, nj), (i, j), grade, wade, road_factor)
            step === nothing && continue
            total = surface[ni, nj] + step + penalty[i, j]
            total < best || continue
            best = total
            step_to = (ni, nj)
        end
        # The walk must strictly descend, which is what makes this terminate; the
        # total of the predecessor equals this cell's cost, so testing the total
        # would never descend.
        (step_to === nothing || _at(surface, step_to) >= _at(surface, cell)) &&
            return Tuple{Int,Int}[]
        cell = step_to
        push!(route, cell)
    end
    return reverse!(route)
end

"""
    approach_basins(f, cost, routes; reach = 30.0) -> Matrix{Int32}

Which corridor each reachable cell funnels into: `1..k` for the index of a route
in `routes` (cell paths or `ApproachRoute`s), `0` for ground that belongs to none.

A cell joins route `i` when route `i` is the cheapest corridor to pass near it,
measured as the extra cost over standing on that corridor: `cost[cell]` minus the
cost of the corridor cell its own descent would join. That is computed as a
multi-source Dijkstra from every route cell where a step between neighbours
costs `|Δcost|`, so the distance found is the cost a walker must give up to reach
that corridor. A cell joins the corridor with the smallest such distance, ties to
the lower route index, and only when the distance is within `reach` metres; the
rest stays `0`.

This is a corridor assignment, not a watershed: a real gate segmentation is the
union-find merge tree of the cost field, where components join at saddles, and
that is not what this does. The colour map's job is to answer "which approach
does this ground feed", and the routes answer that directly.
"""
function approach_basins(f::Field, cost::Matrix{Float32}, routes::AbstractVector;
                         reach::Float64 = 30.0)
    rows, cols = cellcount(f)
    size(cost) == (rows, cols) ||
        throw(DimensionMismatch("cost is $(size(cost)), but the field is $(rows)×$(cols)"))
    basin = zeros(Int32, rows, cols)
    isempty(routes) && return basin

    distance = fill(Inf32, rows, cols)
    queue = CostQueue()
    for (index, route) in enumerate(routes)
        for (i, j) in _path(route)
            isfinite(cost[i, j]) || continue
            # A cell two corridors share belongs to the first of them.
            distance[i, j] == Inf32 || continue
            distance[i, j] = 0.0f0
            basin[i, j] = Int32(index)
            _qpush!(queue, 0.0f0, Int32((j - 1) * rows + i))
        end
    end

    while !_qempty(queue)
        d, packed = _qpop!(queue)
        j = Int((packed - 1) ÷ rows) + 1
        i = Int(packed - (j - 1) * rows)
        d > distance[i, j] && continue
        for (di, dj) in D8STEPS
            ni, nj = i + di, j + dj
            (1 <= ni <= rows && 1 <= nj <= cols) || continue
            isfinite(cost[ni, nj]) || continue
            nd = d + abs(cost[ni, nj] - cost[i, j])
            nd <= Float32(reach) || continue
            nd < distance[ni, nj] || continue
            distance[ni, nj] = nd
            basin[ni, nj] = basin[i, j]
            _qpush!(queue, nd, Int32((nj - 1) * rows + ni))
        end
    end
    return basin
end

"""Metres walked between two neighbouring cells."""
@inline _step_length(f::Field, from::Tuple{Int,Int}, to::Tuple{Int,Int}) =
    f.spacing * ((to[1] != from[1] && to[2] != from[2]) ? sqrt(2.0) : 1.0)

"""Walking length of a cell path in metres, ignoring the slope penalty."""
function route_length(f::Field, route::AbstractVector)
    metres = 0.0
    for n in 2:length(route)
        metres += _step_length(f, route[n - 1], route[n])
    end
    return metres
end

"""Steepest rise per metre of run on a cell path; `0` for a path of one cell."""
function route_worst_grade(f::Field, route::AbstractVector)
    worst = 0.0
    for n in 2:length(route)
        (i, j) = route[n - 1]
        (ni, nj) = route[n]
        grade = abs(Float64(f.height[ni, nj]) - Float64(f.height[i, j])) /
                _step_length(f, (i, j), (ni, nj))
        isfinite(grade) && (worst = max(worst, grade))
    end
    return worst
end

"""Share of a path's cells that lie on road."""
function route_road_share(f::Field, route::AbstractVector)
    isempty(route) && return 0.0
    return count(cell -> f.road[cell[1], cell[2]] > 0, route) / length(route)
end

"""
    approach(f; target, k = 5, spread = 40.0, keep_apart = 80.0, reach = 30.0,
             grade = f.max_grade, wade = 0.6, road_factor = 0.7, seeds = nothing,
             ring = 600.0, seed_mode = ...) -> Approach

The whole answer for one target: cost surface, separated corridors, the corridors
it rejected and the assignment of ground to the ones it kept.

Seeds come from `seeds` when given (an origins file, an explicit list), else from
a ring of `ring` metres around the target, else — `ring = nothing` — from the map
border, which is "the cheapest way in from off the map" and hands back the
nearest edge whatever the target's surroundings look like. `seed_mode` is only a
label for the report.
"""
function approach(f::Field; target::Tuple{Int,Int}, k::Int = 5, spread::Float64 = 40.0,
                  keep_apart::Float64 = 80.0, reach::Float64 = 30.0,
                  grade::Float64 = f.max_grade, wade::Float64 = 0.6,
                  road_factor::Float64 = 0.7, seeds = nothing,
                  ring::Union{Nothing,Float64} = 600.0,
                  seed_mode::String = seeds !== nothing ? "origins" :
                                      (ring === nothing ? "border" : "ring:$(ring)"))
    cost = approach_cost(f; target = target, grade = grade, wade = wade,
                         road_factor = road_factor)
    sources = if seeds !== nothing
        seeds
    elseif ring === nothing
        nothing                                     # the map border
    else
        ring_seeds(f, cost, target; radius = ring)
    end
    routes, duplicates = top_approaches(f, cost; target = target, k = k, spread = spread,
                                        keep_apart = keep_apart, seeds = sources,
                                        grade = grade, wade = wade, road_factor = road_factor)
    basin = approach_basins(f, cost, routes; reach = reach)
    seed_count = sources === nothing ? length(_border_cells(f)) : length(sources)
    return Approach(cost, basin, routes, duplicates, target, seed_mode, seed_count,
                    keep_apart, k)
end

"""Corridor statistics for one target: the numbers `report.md` and `metrics.json` carry."""
function approach_metrics(f::Field, a::Approach)
    rows, cols = cellcount(f)
    reachable = count(isfinite, a.cost)
    area = Float64(reachable) * f.spacing^2
    owned = [count(==(Int32(index)), a.basin) for index in eachindex(a.routes)]
    x, z = cell_center(f, a.target)
    return Dict{String,Any}(
        "approach_target_x" => Float64(x),
        "approach_target_z" => Float64(z),
        "approach_target_cell" => a.target,
        "approach_seed_mode" => a.seed_mode,
        "approach_seed_count" => a.seed_count,
        "approach_keep_apart_m" => a.keep_apart,
        "approach_requested_k" => a.requested_k,
        "approach_reachable_cells" => reachable,
        "approach_reachable_area_m2" => area,
        "approach_reachable_fraction" => rows * cols == 0 ? 0.0 : reachable / (rows * cols),
        "approach_route_count" => length(a.routes),
        "approach_route_bearings" => [route.bearing for route in a.routes],
        "approach_route_seed_distance_m" => [route.distance for route in a.routes],
        "approach_route_lengths_m" => [route.length for route in a.routes],
        "approach_route_worst_grades" => [route.worst_grade for route in a.routes],
        "approach_route_road_share" => [route.road_share for route in a.routes],
        "approach_route_clearance_m" => [route.separation for route in a.routes],
        "approach_route_shared_m" => [route.shared for route in a.routes],
        "approach_corridor_cells" => owned,
        "approach_corridor_share" =>
            [reachable == 0 ? 0.0 : cells / reachable for cells in owned],
        "approach_duplicate_count" => length(a.duplicates),
        "approach_duplicate_of" => [duplicate.duplicate_of for duplicate in a.duplicates],
        "approach_duplicate_lengths_m" => [duplicate.length for duplicate in a.duplicates],
        "approach_duplicate_shared_m" => [duplicate.shared for duplicate in a.duplicates],
    )
end
