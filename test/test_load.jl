using Test, TerrainLab

@testset "load_field round-trips a written dump" begin
    mktempdir() do dir
        f = TerrainLab.Field(
            Float32[1 2; 3 4], Float32[0 0; 0.5 0], Float32[1 1; 0 1],
            2.0, (-10.0, -20.0), 0.6,
        )
        TerrainLab.write_dump(dir, f)
        g = TerrainLab.load_field(dir)
        @test g.height == f.height
        @test g.water == f.water
        @test g.road == f.road
        @test g.spacing == f.spacing
        @test g.origin == f.origin
        @test g.max_grade == f.max_grade
    end
end

@testset "load_field rejects a truncated field" begin
    mktempdir() do dir
        f = TerrainLab.Field(Float32[1 2; 3 4], zeros(Float32, 2, 2), zeros(Float32, 2, 2), 1.0, (0.0, 0.0), 0.5)
        TerrainLab.write_dump(dir, f)
        write(joinpath(dir, "field.bin"), "short")
        err = try; TerrainLab.load_field(dir); nothing; catch e; e; end
        @test err isa ErrorException
        @test occursin("field.bin", sprint(showerror, err))
        @test occursin("48", sprint(showerror, err))   # expected byte count is named
    end
end

@testset "cellcount reports the grid size" begin
    f = TerrainLab.Field(zeros(Float32, 3, 5), zeros(Float32, 3, 5), zeros(Float32, 3, 5), 1.0, (0.0, 0.0), 0.5)
    @test TerrainLab.cellcount(f) == (3, 5)
end
