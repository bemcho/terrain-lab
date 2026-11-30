"""
Every distinct way a place can be approached, for level and chapter design.

The question a level designer asks about a target is not "can I walk there" but
"how many different ways in are there, and what does each cost". `reach.jl`
answers the first with a flood fill; this file answers the second with a Dijkstra
cost surface towards the target, a set of extracted corridors, and a corridor
assignment for the ground around them.
"""

"""
A target and the corridors that lead to it.

`cost[i, j]` is the cheapest walk in metres-of-cost from cell `(i, j)` to
`target`, `Inf` where no walk exists. `basin[i, j]` names the corridor (index
into `routes`) that cell funnels into, `0` where it funnels into none.
`routes` runs from a seed cell to `target`, cheapest first.
"""
struct Approach
    cost::Matrix{Float32}
    basin::Matrix{Int32}
    routes::Vector{Vector{Tuple{Int,Int}}}
    target::Tuple{Int,Int}
end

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
    _cost_surface(f, sources; grade, wade, road_factor, penalty = nothing)

8-neighbour Dijkstra from every `sources` cell at once: the cheapest cost of a
walk from any of them to each cell, `Inf` where none exists. `penalty[cell]`
metres are added for entering that cell, which is how `top_approaches` makes the
next search prefer a corridor it has not spent yet.
"""
function _cost_surface(f::Field, sources; grade::Float64, wade::Float64,
                       road_factor::Float64,
                       penalty::Union{Nothing,Matrix{Float32}} = nothing)
    rows, cols = cellcount(f)
    cost = fill(Inf32, rows, cols)
    queue = CostQueue()
    for (i, j) in sources
        (1 <= i <= rows && 1 <= j <= cols) || continue
        _passable(f, i, j, wade) || continue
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

"""The target a cost surface was built from: its single cell that costs nothing."""
function _target_of(cost::Matrix{Float32})
    for j in axes(cost, 2), i in axes(cost, 1)
        cost[i, j] == 0.0f0 && return (i, j)
    end
    throw(ArgumentError("cost surface has no zero-cost cell, so it has no target"))
end

"""
    top_approaches(f, cost; k = 5, spread = 40.0, seeds = nothing, ...)

Up to `k` distinct approach corridors, cheapest first, each a cell path from a
seed cell to the target.

The first corridor is the cheapest walk in from any seed. Each following corridor
is extracted from the same geometry with `spread` metres of extra cost charged
for every cell an earlier corridor already uses, so the search has to look
somewhere else. A map with only one way in returns the same corridors through
the same gap, which is the honest answer: `spread` buys a different corridor,
never a different rule about what is passable.

`seeds` defaults to every cell on the grid border; pass the cells you care about
(`--origins`) to ask how a target is approached from a particular side. Returns
an empty vector, with a warning, when the target is not reachable from any seed.
The `grade`, `wade` and `road_factor` here must match the ones `cost` was built
with, because every corridor is re-searched on the same geometry.
"""
function top_approaches(f::Field, cost::Matrix{Float32}; target::Tuple{Int,Int} = _target_of(cost),
                        k::Int = 5, spread::Float64 = 40.0, seeds = nothing,
                        grade::Float64 = f.max_grade, wade::Float64 = 0.6,
                        road_factor::Float64 = 0.7)
    rows, cols = cellcount(f)
    size(cost) == (rows, cols) ||
        throw(DimensionMismatch("cost is $(size(cost)), but the field is $(rows)×$(cols)"))
    sources = seeds === nothing ? _border_cells(f) : collect(seeds)

    penalty = zeros(Float32, rows, cols)
    routes = Vector{Vector{Tuple{Int,Int}}}()
    for _ in 1:k
        surface = _cost_surface(f, sources; grade = grade, wade = wade,
                                road_factor = road_factor, penalty = penalty)
        isfinite(_at(surface, target)) || break
        route = _walk_back(f, surface, target, penalty, grade, wade, road_factor)
        isempty(route) && break
        push!(routes, route)
        for (i, j) in route
            penalty[i, j] += Float32(spread)
        end
    end

    isempty(routes) && @warn "no approach: the target is not reachable from any seed cell"
    return routes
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
in `routes`, `0` for ground that belongs to none.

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
        for (i, j) in route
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

"""Walking length of a cell path in metres, ignoring the slope penalty."""
function route_length(f::Field, route::AbstractVector)
    metres = 0.0
    for n in 2:length(route)
        (i, j) = route[n - 1]
        (ni, nj) = route[n]
        metres += f.spacing * ((ni != i && nj != j) ? sqrt(2.0) : 1.0)
    end
    return metres
end

"""Steepest rise per metre of run on a cell path; `0` for a path of one cell."""
function route_worst_grade(f::Field, route::AbstractVector)
    worst = 0.0
    for n in 2:length(route)
        (i, j) = route[n - 1]
        (ni, nj) = route[n]
        step = f.spacing * ((ni != i && nj != j) ? sqrt(2.0) : 1.0)
        grade = abs(Float64(f.height[ni, nj]) - Float64(f.height[i, j])) / step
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
    approach(f; target, k = 5, spread = 40.0, reach = 30.0, grade = f.max_grade,
             wade = 0.6, road_factor = 0.7, seeds = nothing) -> Approach

The whole answer for one target: cost surface, corridors, and the corridor
assignment over the ground around them.
"""
function approach(f::Field; target::Tuple{Int,Int}, k::Int = 5, spread::Float64 = 40.0,
                  reach::Float64 = 30.0, grade::Float64 = f.max_grade,
                  wade::Float64 = 0.6, road_factor::Float64 = 0.7, seeds = nothing)
    cost = approach_cost(f; target = target, grade = grade, wade = wade,
                         road_factor = road_factor)
    routes = top_approaches(f, cost; target = target, k = k, spread = spread, seeds = seeds,
                            grade = grade, wade = wade, road_factor = road_factor)
    basin = approach_basins(f, cost, routes; reach = reach)
    return Approach(cost, basin, routes, target)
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
        "approach_reachable_cells" => reachable,
        "approach_reachable_area_m2" => area,
        "approach_reachable_fraction" => rows * cols == 0 ? 0.0 : reachable / (rows * cols),
        "approach_route_count" => length(a.routes),
        "approach_route_lengths_m" => [route_length(f, route) for route in a.routes],
        "approach_route_worst_grades" => [route_worst_grade(f, route) for route in a.routes],
        "approach_route_road_share" => [route_road_share(f, route) for route in a.routes],
        "approach_corridor_cells" => owned,
        "approach_corridor_share" =>
            [reachable == 0 ? 0.0 : cells / reachable for cells in owned],
    )
end
