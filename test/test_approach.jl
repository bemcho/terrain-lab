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

@testset "a wall with one gap: cost is finite both sides and every corridor uses the gap" begin
    f = walled_wall([5])
    cost = TerrainLab.approach_cost(f; target = (5, 7))
    @test all(isfinite, cost[:, 1:2])      # the gap lets the whole left side through
    @test all(isfinite, cost[:, 4:9])      # and the right side, where the target sits
    @test count(isfinite, cost[:, 3]) == 1 # only the gap cell crosses the wall column
    @test cost[5, 5] ≈ 2.0f0              # two flat metres from the target

    routes = TerrainLab.top_approaches(f, cost; target = (5, 7), k = 2, spread = 40.0,
                                      seeds = walled_seeds(9))
    @test length(routes) == 2
    # One gap means one crossing, so the spread penalty cannot buy a second corridor.
    @test all(r -> (5, 3) in r, routes)
    @test all(r -> last(r) == (5, 7), routes)
    @test all(r -> first(r)[2] == 1, routes)
end

@testset "two gaps give two corridors through different gaps" begin
    f = walled_wall([2, 8])
    cost = TerrainLab.approach_cost(f; target = (5, 7))
    @test all(isfinite, cost[:, 4:9])

    routes = TerrainLab.top_approaches(f, cost; target = (5, 7), k = 2, spread = 100.0,
                                      seeds = walled_seeds(9))
    @test length(routes) == 2
    gaps(route) = sort([i for (i, j) in route if j == 3])
    @test length(gaps(routes[1])) == 1
    @test length(gaps(routes[2])) == 1
    @test Set(routes[1]) != Set(routes[2])
    @test gaps(routes[1]) != gaps(routes[2])
end

@testset "a pit steeper than the grade: unreachable, no routes, no corridors" begin
    h = zeros(Float32, 7, 7)
    h[3:5, 3:5] .= -10.0f0            # a pit the grade limit cannot climb out of
    f = TerrainLab.Field(h, zeros(Float32, 7, 7), zeros(Float32, 7, 7), 1.0, (0.0, 0.0), 0.4)

    cost = TerrainLab.approach_cost(f; target = (4, 4))
    @test cost[4, 4] == 0.0f0
    @test count(isfinite, cost) == 9   # the pit floor and nothing outside it
    @test count(!isfinite, cost) == 40

    routes = TerrainLab.top_approaches(f, cost; target = (4, 4), k = 3)
    @test isempty(routes)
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
    first_run = TerrainLab.approach(f; target = (6, 6), k = 3)
    second_run = TerrainLab.approach(f; target = (6, 6), k = 3)
    @test first_run.cost == second_run.cost
    @test first_run.routes == second_run.routes
    @test first_run.basin == second_run.basin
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

@testset "approach PNGs" begin
    height = Float32[0.4 * (sin(i / 2) + cos(j / 3)) for i in 1:12, j in 1:12]
    f = TerrainLab.Field(height, zeros(Float32, 12, 12), zeros(Float32, 12, 12),
                         2.0, (0.0, 0.0), 0.5)
    a = TerrainLab.approach(f; target = (6, 6), k = 3)
    mktempdir() do dir
        files = [TerrainLab.write_approach(f, a, dir), TerrainLab.write_approaches(f, a, dir)]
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
               --approach 3.0,3.0 --top-k 2`
        @test success(cmd)
        report = read(joinpath(out, "report.md"), String)
        @test occursin("## Approaches to (3, 3)", report)
        @test occursin("| route | length m | worst grade | road share |", report)
        metrics = read(joinpath(out, "metrics.json"), String)
        @test occursin("\"approach_route_count\": 2", metrics)
        @test occursin("\"approach_reachable_fraction\": 1.0", metrics)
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
