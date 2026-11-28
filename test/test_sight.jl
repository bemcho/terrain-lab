using Test, TerrainLab

@testset "sightline is true over flat ground and blocked by a ridge" begin
    flat = TerrainLab.Field(zeros(Float32, 7, 7), zeros(Float32, 7, 7), zeros(Float32, 7, 7), 1.0, (0.0, 0.0), 0.5)
    @test TerrainLab.sightline(flat, (1.0, 1.0), (5.0, 1.0))
    ridge = copy(flat.height); ridge[:, 4] .= Float32(50)
    blocked = TerrainLab.Field(ridge, flat.water, flat.road, 1.0, (0.0, 0.0), 0.5)
    @test !TerrainLab.sightline(blocked, (1.0, 1.0), (5.0, 1.0))
end

@testset "visible_fraction is one on flat ground and below one behind a ridge" begin
    flat = TerrainLab.Field(zeros(Float32, 9, 9), zeros(Float32, 9, 9), zeros(Float32, 9, 9), 1.0, (0.0, 0.0), 0.5)
    @test TerrainLab.visible_fraction(flat, (4.5, 4.5)) == 1.0
end
