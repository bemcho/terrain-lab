using Test, TerrainLab

@testset "write_plots creates the three PNGs" begin
    mktempdir() do dir
        f = TerrainLab.Field(zeros(Float32, 8, 8), zeros(Float32, 8, 8), zeros(Float32, 8, 8), 1.0, (0.0, 0.0), 0.5)
        files = TerrainLab.write_plots(f, dir)
        @test length(files) == 3
        for p in files
            @test isfile(p)
            @test filesize(p) > 1000
        end
    end
end
