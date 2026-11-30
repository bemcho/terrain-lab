using Test, TerrainLab

TerrainLab.ensure_plots()

@testset "the drawn matrix puts world x on the horizontal axis" begin
    # A 4-row x 9-column field: row = +z (north), column = +x (east).
    grid = zeros(Float32, 4, 9)
    grid[1, :] .= 1.0f0          # the southern edge (row 1), all the way across
    drawn = Base.invokelatest(heatmap_matrix, grid)
    # Makie draws drawn[i, j] at (x = i, y = j), so a transposed-by-hand grid
    # would render this as a vertical stripe on the left, with only 4 x values.
    @test size(drawn) == (9, 4)
    @test all(drawn[:, 1] .== 1.0f0)       # y = 1, every x: a horizontal edge
    @test all(drawn[:, 2:end] .== 0.0f0)
end

@testset "world axes run from the origin in metres" begin
    field = Field(zeros(Float32, 4, 9), zeros(Float32, 4, 9), zeros(Float32, 4, 9),
                  2.0, (-8.0, 4.0), 0.66)
    xs, ys = Base.invokelatest(world_axes, field)
    @test length(xs) == 9 && length(ys) == 4
    @test xs[1] ≈ -8.0 && xs[end] ≈ -8.0 + 2.0 * 8
    @test ys[1] ≈ 4.0 && ys[end] ≈ 4.0 + 2.0 * 3
end

@testset "plots render with world labels" begin
    rows, cols = 6, 10
    height = Float32[sin(i / 3) * cos(j / 4) for i in 1:rows, j in 1:cols]
    field = Field(height, zeros(Float32, rows, cols), zeros(Float32, rows, cols),
                  2.0, (-10.0, -6.0), 0.66)
    out = mktempdir()
    paths = Base.invokelatest(write_plots, field, out; start = (2, 2))
    @test length(paths) == 4
    @test all(isfile, paths)
    @test Set(basename.(paths)) == Set(["slope.png", "drainage.png", "reach.png", "sight.png"])
end
