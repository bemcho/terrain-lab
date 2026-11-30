using Test, TerrainLab

# Synthetic fields, built by hand: every case here is a corridor question small
# enough to answer on paper, so a failure names the geometry rather than a number.

"""Flat ground with a raised wall across column 3, open only at `gaps` (rows)."""
function walled_wall(gaps::Vector{Int}; side::Int = 9)
    h = fill(Float32(-10), side, side)
    h[:, 3] .= 0.0f0
    for gap in gaps
        h[gap, 3] = -10.0f0
    end
    return TerrainLab.Field(h, zeros(Float32, side, side), zeros(Float32, side, side),
                            1.0, (0.0, 0.0), 0.4)
end

"""Left-border cells: seeds that force the walk to cross the wall to get in."""
walled_seeds(side::Int) = [(i, 1) for i in 1:side]

paths(routes) = [route.path for route in routes]

@testset "a wall with one gap: one way in, and k = 3 says so" begin
    f = walled_wall([5])
    cost = TerrainLab.approach_cost(f; target = (5, 7))
    @test all(isfinite, cost[:, 1:2])      # the gap lets the whole left side through
    @test all(isfinite, cost[:, 4:9])      # and the right side, where the target sits
    @test count(isfinite, cost[:, 3]) == 1 # only the gap cell crosses the wall column
    @test cost[5, 5] ≈ 2.0f0              # two flat metres from the target

    routes, duplicates = TerrainLab.top_approaches(f, cost; target = (5, 7), k = 3,
                                                  keep_apart = 2.0, seeds = walled_seeds(9))
    # The gap is on the first corridor, so it is closed for the next search: one way in.
    @test length(routes) < 3
    @test length(routes) == 1
    @test isempty(duplicates)              # nothing even got through to be a duplicate
    @test (5, 3) in only(routes).path
    @test last(only(routes).path) == (5, 7)
    @test first(only(routes).path)[2] == 1
end

@testset "two gaps give two corridors through different gaps" begin
    f = walled_wall([2, 8])
    cost = TerrainLab.approach_cost(f; target = (5, 7))
    @test all(isfinite, cost[:, 4:9])

    routes, _ = TerrainLab.top_approaches(f, cost; target = (5, 7), k = 2, spread = 100.0,
                                         keep_apart = 2.0, seeds = walled_seeds(9))
    @test length(routes) == 2
    gaps(route) = sort([i for (i, j) in route if j == 3])
    @test length(gaps(routes[1].path)) == 1
    @test length(gaps(routes[2].path)) == 1
    @test Set(routes[1].path) != Set(routes[2].path)
    @test gaps(routes[1].path) != gaps(routes[2].path)
    @test routes[1].separation == Inf      # the first corridor has nothing to clear
    @test routes[2].separation > 0
end

@testset "the duplicate rule rejects a path that shadows an earlier one" begin
    f = TerrainLab.Field(zeros(Float32, 20, 20), zeros(Float32, 20, 20),
                         zeros(Float32, 20, 20), 1.0, (0.0, 0.0), 0.5)
    earlier = [(5, j) for j in 20:-1:10]
    same = [(5, j) for j in 20:-1:10]
    beside = [(6, j) for j in 20:-1:10]      # a parallel line, one metre over
    away = [(15, j) for j in 20:-1:10]

    shadows = TerrainLab.clearance(f, same, [earlier]; keep_apart = 80.0)
    @test shadows.separation == 0.0
    @test shadows.shared ≈ TerrainLab.route_length(f, same)
    @test TerrainLab.duplicate_route(f, same, shadows)

    parallel = TerrainLab.clearance(f, beside, [earlier]; keep_apart = 80.0)
    @test parallel.separation ≈ 1.0
    @test TerrainLab.duplicate_route(f, beside, parallel)

    aside = TerrainLab.clearance(f, away, [earlier]; keep_apart = 5.0)
    @test aside.separation ≈ 10.0
    @test aside.shared == 0.0
    @test !TerrainLab.duplicate_route(f, away, aside)

    # A tight keep-apart lets a parallel path through: it is a corridor of its own.
    tight = TerrainLab.clearance(f, beside, [earlier]; keep_apart = 0.5)
    @test tight.shared == 0.0
    @test !TerrainLab.duplicate_route(f, beside, tight)
end

@testset "ring seeds land on the circle and only on reachable ground" begin
    h = zeros(Float32, 21, 21)
    h[1:10, 1:10] .= 10.0f0          # a sealed block: too steep to step up on
    f = TerrainLab.Field(h, zeros(Float32, 21, 21), zeros(Float32, 21, 21),
                         1.0, (0.0, 0.0), 0.4)
    cost = TerrainLab.approach_cost(f; target = (11, 16))
    seeds = TerrainLab.ring_seeds(f, cost, (11, 16); radius = 6.0)
    @test 0 < length(seeds) < 24     # bearings onto the block and off the grid are dropped
    x, z = TerrainLab.cell_center(f, (11, 16))
    for (i, j) in seeds
        sx, sz = TerrainLab.cell_center(f, (i, j))
        @test abs(hypot(sx - x, sz - z) - 6.0) <= f.spacing   # on the circle, to a cell
        @test isfinite(cost[i, j])                          # and reachable from the target
        @test 1 <= i <= 21 && 1 <= j <= 21
    end
end

@testset "a pit steeper than the grade: unreachable, no routes, no corridors" begin
    h = zeros(Float32, 7, 7)
    h[3:5, 3:5] .= -10.0f0            # a pit the grade limit cannot climb out of
    f = TerrainLab.Field(h, zeros(Float32, 7, 7), zeros(Float32, 7, 7), 1.0, (0.0, 0.0), 0.4)

    cost = TerrainLab.approach_cost(f; target = (4, 4))
    @test cost[4, 4] == 0.0f0
    @test count(isfinite, cost) == 9   # the pit floor and nothing outside it
    @test count(!isfinite, cost) == 40

    routes, duplicates = TerrainLab.top_approaches(f, cost; target = (4, 4), k = 3)
    @test isempty(routes)
    @test isempty(duplicates)
    @test all(==(Int32(0)), TerrainLab.approach_basins(f, cost, routes; reach = 30.0))
end

@testset "a river deeper than wade blocks, a ford at wade depth does not" begin
    height = zeros(Float32, 5, 7)
    road = zeros(Float32, 5, 7)
    deep = zeros(Float32, 5, 7)
    deep[:, 4] .= 1.0f0             # a river too deep to wade

    blocked = TerrainLab.approach_cost(
        TerrainLab.Field(height, deep, road, 1.0, (0.0, 0.0), 0.5); target = (3, 1), wade = 0.6)
    @test all(isfinite, blocked[:, 1:3])
    @test all(!isfinite, blocked[:, 4:7])  # the far bank is out of reach

    ford = copy(deep)
    ford[3, 4] = 0.6f0             # the depth plane is Float32, so the wade limit is too
    crossed = TerrainLab.approach_cost(
        TerrainLab.Field(height, ford, road, 1.0, (0.0, 0.0), 0.5); target = (3, 1), wade = 0.6)
    @test all(isfinite, crossed[:, 5:7])       # the far bank is open once the ford is
    @test count(isfinite, crossed[:, 4]) == 1  # and the ford is the only way across
    @test count(isfinite, crossed) > count(isfinite, blocked)
end

@testset "a road is cheaper than the same ground off it" begin
    height = zeros(Float32, 1, 9)
    zeros9 = zeros(Float32, 1, 9)
    plain = TerrainLab.Field(height, zeros9, zeros9, 1.0, (0.0, 0.0), 0.5)
    paved = TerrainLab.Field(height, zeros9, ones(Float32, 1, 9), 1.0, (0.0, 0.0), 0.5)

    off = TerrainLab.approach_cost(plain; target = (1, 1))
    on = TerrainLab.approach_cost(paved; target = (1, 1), road_factor = 0.7)
    @test off[1, 9] ≈ 8.0f0
    @test on[1, 9] ≈ 8.0f0 * 0.7f0
    @test on[1, 9] < off[1, 9]
end

@testset "approach is deterministic" begin
    height = Float32[0.5 * (sin(i / 2) + cos(j / 3)) for i in 1:12, j in 1:12]
    f = TerrainLab.Field(height, zeros(Float32, 12, 12), zeros(Float32, 12, 12),
                         2.0, (0.0, 0.0), 0.5)
    first_run = TerrainLab.approach(f; target = (6, 6), k = 3, ring = 8.0)
    second_run = TerrainLab.approach(f; target = (6, 6), k = 3, ring = 8.0)
    @test first_run.cost == second_run.cost
    @test first_run.basin == second_run.basin
    @test paths(first_run.routes) == paths(second_run.routes)
    @test [route.bearing for route in first_run.routes] ==
          [route.bearing for route in second_run.routes]
    @test length(first_run.duplicates) == length(second_run.duplicates)
end

@testset "approach routes are measured in metres, grade and road share" begin
    height = zeros(Float32, 1, 5)
    height[1, 4] = 1.0f0           # a 1 m rise over the 1 m step into it: grade 1
    road = zeros(Float32, 1, 5)
    road[1, 3] = 1.0f0
    f = TerrainLab.Field(height, zeros(Float32, 1, 5), road, 1.0, (0.0, 0.0), 1.0)
    route = [(1, 1), (1, 2), (1, 3), (1, 4), (1, 5)]
    @test TerrainLab.route_length(f, route) ≈ 4.0
    @test TerrainLab.route_worst_grade(f, route) ≈ 1.0
    @test TerrainLab.route_road_share(f, route) ≈ 0.2   # one of five cells is road
end

@testset "a route's origin is a compass bearing and a straight-line distance" begin
    f = TerrainLab.Field(zeros(Float32, 40, 40), zeros(Float32, 40, 40),
                         zeros(Float32, 40, 40), 1.0, (0.0, 0.0), 0.5)
    a = TerrainLab.approach(f; target = (20, 20), k = 4, ring = 12.0, keep_apart = 3.0)
    @test !isempty(a.routes)
    for route in a.routes
        @test 0.0 <= route.bearing < 360.0
        @test route.distance ≈ 12.0 atol = 1.5        # seeded on the 12 m ring
        # The bearing points at the seed: north is +z, east is +x.
        i, j = route.path[1]
        ti, tj = a.target
        @test route.bearing ≈ mod(rad2deg(atan(j - tj, i - ti)), 360.0) atol = 1.0
    end
    @test a.seed_mode == "ring:12.0"
    @test a.seed_count > 0
end

@testset "approach PNGs" begin
    height = Float32[0.4 * (sin(i / 2) + cos(j / 3)) for i in 1:12, j in 1:12]
    f = TerrainLab.Field(height, zeros(Float32, 12, 12), zeros(Float32, 12, 12),
                         2.0, (0.0, 0.0), 0.5)
    a = TerrainLab.approach(f; target = (6, 6), k = 3, ring = 10.0)
    TerrainLab.ensure_plots()
    mktempdir() do dir
        files = [Base.invokelatest(TerrainLab.write_approach, f, a, dir),
                 Base.invokelatest(TerrainLab.write_approaches, f, a, dir)]
        @test basename.(files) == ["approach.png", "approaches.png"]
        for path in files
            @test isfile(path)
            @test filesize(path) > 1000
        end
    end
end

@testset "the CLI writes the approach section and its metrics" begin
    mktempdir() do dir
        dump = joinpath(dir, "dump")
        out = joinpath(dir, "out")
        TerrainLab.write_dump(dump, TerrainLab.Field(
            zeros(Float32, 8, 8), zeros(Float32, 8, 8), zeros(Float32, 8, 8),
            1.0, (0.0, 0.0), 0.5))
        cli = joinpath(@__DIR__, "..", "bin", "terrain-lab.jl")
        project = joinpath(@__DIR__, "..")
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$project $cli --dump $dump --out $out
               --approach 3.0,3.0 --top-k 2 --seed-from ring:2.0 --keep-apart 1.0`
        @test success(cmd)
        report = read(joinpath(out, "report.md"), String)
        @test occursin("## Approaches to (3, 3)", report)
        @test occursin("ring of 2 m", report)
        @test occursin("| route | bearing |", report)
        metrics = read(joinpath(out, "metrics.json"), String)
        @test occursin("\"approach_seed_mode\": \"ring:2.0\"", metrics)
        @test occursin("\"approach_keep_apart_m\": 1.0", metrics)
        @test occursin("\"approach_reachable_fraction\": 1.0", metrics)
    end
end

@testset "the CLI can still seed on the map border" begin
    mktempdir() do dir
        dump = joinpath(dir, "dump")
        out = joinpath(dir, "out")
        TerrainLab.write_dump(dump, TerrainLab.Field(
            zeros(Float32, 8, 8), zeros(Float32, 8, 8), zeros(Float32, 8, 8),
            1.0, (0.0, 0.0), 0.5))
        cli = joinpath(@__DIR__, "..", "bin", "terrain-lab.jl")
        project = joinpath(@__DIR__, "..")
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$project $cli --dump $dump --out $out
               --approach 3.0,3.0 --seed-from border --top-k 1`
        @test success(cmd)
        report = read(joinpath(out, "report.md"), String)
        @test occursin("the map border", report)
        @test occursin("| 1 |", report)
    end
end

@testset "the real dump: the crater floor is free and the rim walls something off" begin
    dump = expanduser("~/Projects/RustWorld/roadside-picnic-overwatch/target/terrain-lab")
    if !isfile(joinpath(dump, "field.bin"))
        @info "no terrain dump at $dump: skipping the real-field approach test"
        @test true
    else
        f = TerrainLab.load_field(dump)
        target = TerrainLab.cell_at(f, 1216.5, 348.0)   # the Golden Sphere's crater
        cost = TerrainLab.approach_cost(f; target = target)
        @test cost[target[1], target[2]] == 0.0f0
        @test count(!isfinite, cost) > 0
    end
end
