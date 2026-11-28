using Test, TerrainLab

flat(n=4) = TerrainLab.Field(zeros(Float32, n, n), zeros(Float32, n, n), zeros(Float32, n, n), 1.0, (0.0, 0.0), 0.5)

@testset "slope is zero on flat ground" begin
    f = flat()
    @test all(iszero, TerrainLab.slope(f))
end

@testset "slope reports one rise per cell on a constant ramp" begin
    h = Float32[0 0 0; 1 1 1; 2 2 2]           # rises 1 m per row, spacing 1 m
    f = TerrainLab.Field(h, zeros(Float32, 3, 3), zeros(Float32, 3, 3), 1.0, (0.0, 0.0), 0.5)
    s = TerrainLab.slope(f)
    @test maximum(s) ≈ 1.0f0
end

@testset "flow accumulation is at least one everywhere and larger downhill" begin
    h = Float32[3 3 3; 2 2 2; 1 1 1]           # drains toward the last row
    f = TerrainLab.Field(h, zeros(Float32, 3, 3), zeros(Float32, 3, 3), 1.0, (0.0, 0.0), 0.5)
    a = TerrainLab.flow_accumulation(f)
    @test minimum(a) >= 1
    @test sum(a[3, :]) > sum(a[1, :])
end

@testset "flat ground does not divide by zero and still accumulates" begin
    a = TerrainLab.flow_accumulation(flat())
    @test all(isfinite, a)
    @test minimum(a) >= 1
end

@testset "nonfinite_count counts NaN and Inf" begin
    h = Float32[0 NaN; Inf 1]
    f = TerrainLab.Field(h, zeros(Float32, 2, 2), zeros(Float32, 2, 2), 1.0, (0.0, 0.0), 0.5)
    @test TerrainLab.nonfinite_count(f) == 2
end

@testset "slope_histogram counts every finite cell once" begin
    f = flat()
    bins = TerrainLab.slope_histogram(f; bins=4)
    @test length(bins) == 4
    @test sum(b -> b[3], bins) == 16
end
