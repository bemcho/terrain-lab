using Test, TerrainLab

function walled()
    h = fill(Float32(-10), 5, 5); h[:, 3] .= Float32(0)   # a wall of higher ground mid-grid
    TerrainLab.Field(h, zeros(Float32, 5, 5), zeros(Float32, 5, 5), 1.0, (0.0, 0.0), 0.4)
end

@testset "reachable covers everything on flat ground" begin
    f = TerrainLab.Field(zeros(Float32, 4, 4), zeros(Float32, 4, 4), zeros(Float32, 4, 4), 1.0, (0.0, 0.0), 0.5)
    r = TerrainLab.reachable(f; start=(1, 1))
    @test r.reached_cells == 16
    @test all(isfinite, r.distance)
end

@testset "reachable stops at ground too steep for the grade limit" begin
    r = TerrainLab.reachable(walled(); start=(1, 1), grade=0.2)
    @test r.reached_cells < 25
    @test r.mask[1, 1]
    @test all(r.mask[:, 1:2])   # the near side of the wall is reachable
    @test !any(r.mask[:, 4:5])  # the far side stays dark
end

@testset "distance grows with the walk" begin
    f = TerrainLab.Field(zeros(Float32, 5, 1), zeros(Float32, 5, 1), zeros(Float32, 5, 1), 2.0, (0.0, 0.0), 0.5)
    r = TerrainLab.reachable(f; start=(1, 1))
    @test r.distance[5, 1] ≈ 8.0f0
end
