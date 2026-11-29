using Test, TerrainLab

# A parabola with its maximum at (3, -1), used for both swarm recipes.
parabola(x) = -((x[1] - 3)^2 + (x[2] + 1)^2)

@testset "particle swarm maximises a parabola" begin
    result = particle_swarm(parabola, [-5.0, -5.0], [5.0, 5.0]; seed = 7)
    @test result.score > -0.01
    @test result.best[1] ≈ 3.0 atol = 0.1
    @test result.best[2] ≈ -1.0 atol = 0.1
    @test length(result.history) == 120
end

@testset "firefly maximises a parabola" begin
    result = firefly_algorithm(parabola, [-5.0, -5.0], [5.0, 5.0]; seed = 7)
    @test result.score > -0.01
    @test result.best[1] ≈ 3.0 atol = 0.1
    @test result.best[2] ≈ -1.0 atol = 0.1
    @test length(result.history) == 120
end

@testset "both swarms are deterministic for a seed" begin
    for recipe in (particle_swarm, firefly_algorithm)
        first_run = recipe(parabola, [-5.0, -5.0], [5.0, 5.0]; seed = 3)
        second_run = recipe(parabola, [-5.0, -5.0], [5.0, 5.0]; seed = 3)
        @test first_run.best == second_run.best
        @test first_run.score == second_run.score
        @test first_run.history == second_run.history
    end
end

@testset "both swarms stay inside the box" begin
    lower = [-0.5, 2.0]
    upper = [1.5, 8.0]
    for recipe in (particle_swarm, firefly_algorithm)
        result = recipe(parabola, lower, upper; seed = 5)
        @test all(lower .<= result.best)
        @test all(result.best .<= upper)
    end
end

@testset "coverage_score is 1.0 on flat ground" begin
    rows, cols = 21, 21
    flat = Field(zeros(Float32, rows, cols), zeros(Float32, rows, cols),
                 zeros(Float32, rows, cols), 2.0, (0.0, 0.0), 0.66)
    @test coverage_score(flat, [20.0]; x = 20.0, height = 2.0, samples = 21) ≈ 1.0
    @test coverage_score(flat, range(0.0, 40.0; length = 12); x = 20.0, height = 2.0, samples = 21) ≈ 1.0
end

@testset "twelve guns see more than one behind a ridge" begin
    rows, cols = 21, 21
    height = zeros(Float32, rows, cols)
    height[9:13, 11] .= 60.0f0            # a short wall across the middle
    ridge = Field(height, zeros(Float32, rows, cols), zeros(Float32, rows, cols),
                  2.0, (0.0, 0.0), 0.66)
    one = coverage_score(ridge, [20.0]; x = 40.0, height = 2.0, samples = 21)
    twelve = coverage_score(ridge, range(0.0, 40.0; length = 12); x = 40.0, height = 2.0, samples = 21)
    @test one < twelve
end

@testset "optimize_guns returns guns inside the requested range" begin
    rows, cols = 21, 21
    flat = Field(zeros(Float32, rows, cols), zeros(Float32, rows, cols),
                 zeros(Float32, rows, cols), 2.0, (0.0, 0.0), 0.66)
    result = optimize_guns(flat; algorithm = :pso, guns = 12, x = 20.0,
                           z_start = 4.0, z_end = 36.0, height = 2.0,
                           samples = 21, seed = 1)
    @test length(result.zs) == 12
    @test all(4.0 .<= result.zs)
    @test all(result.zs .<= 36.0)
    @test 0.0 <= result.score <= 1.0
end
