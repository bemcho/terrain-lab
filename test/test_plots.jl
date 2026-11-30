using Test, TerrainLab

@testset "write_plots creates the four PNGs" begin
    TerrainLab.ensure_plots()
    mktempdir() do dir
        f = TerrainLab.Field(zeros(Float32, 8, 8), zeros(Float32, 8, 8), zeros(Float32, 8, 8), 1.0, (0.0, 0.0), 0.5)
        files = Base.invokelatest(TerrainLab.write_plots, f, dir)
        @test length(files) == 4
        @test Set(basename.(files)) == Set(["slope.png", "drainage.png", "reach.png", "sight.png"])
        for p in files
            @test isfile(p)
            @test filesize(p) > 1000
        end
    end
end
