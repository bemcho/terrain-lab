@testset "an observer sees its own cell and a flat field's rest" begin
    rows, cols = 21, 21
    flat = Field(zeros(Float32, rows, cols), zeros(Float32, rows, cols),
                 zeros(Float32, rows, cols), 2.0, (0.0, 0.0), 0.66)
    view = viewshed(flat, (20.0, 20.0); eye_height = 2.0, max_samples = 21)
    @test size(view) == (21, 21)
    @test view[11, 11]                     # its own cell
    @test all(view)                        # nothing blocks on flat ground
end

@testset "a ridge hides what is behind it" begin
    rows, cols = 21, 21
    height = zeros(Float32, rows, cols)
    height[:, 11] .= 60.0f0               # a wall down the middle column
    field = Field(height, zeros(Float32, rows, cols), zeros(Float32, rows, cols),
                  2.0, (0.0, 0.0), 0.66)
    # Observer at the east edge (x = 40 m, column 21); the wall is at x = 20 m (column 11).
    view = viewshed(field, (40.0, 20.0); eye_height = 2.0, max_samples = 21)
    @test view[11, 18]                    # between observer and wall
    @test view[11, 21]                    # its own cell
    @test !view[11, 5]                    # behind the wall
end

@testset "coverage is the union of the observers" begin
    rows, cols = 21, 21
    field = Field(zeros(Float32, rows, cols), zeros(Float32, rows, cols),
                  zeros(Float32, rows, cols), 2.0, (0.0, 0.0), 0.66)
    seen = coverage([viewshed(field, (0.0, 0.0); max_samples = 21),
                     viewshed(field, (40.0, 40.0); max_samples = 21)])
    @test size(seen) == (21, 21)
    @test all(seen)
    @test coverage(SightGrid[]) === nothing
end

@testset "observer lists parse from a file" begin
    dir = mktempdir()
    path = joinpath(dir, "observers.txt")
    write(path, "# x, z, eye height above ground\n-1219.5, 72, 9\n100, -50\n")
    observers = load_observers(path)
    @test length(observers) == 2
    @test observers[1].x ≈ -1219.5 && observers[1].z ≈ 72.0 && observers[1].height ≈ 9.0
    @test observers[2].height ≈ 1.7      # the default eye height
end
