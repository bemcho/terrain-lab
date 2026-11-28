using Test, TerrainLab

@testset "analyse summarises a flat field" begin
    f = TerrainLab.Field(zeros(Float32, 6, 6), zeros(Float32, 6, 6), zeros(Float32, 6, 6), 1.0, (0.0, 0.0), 0.5)
    r = TerrainLab.analyse(f; start=(1, 1))
    @test r["cells"] == 36
    @test r["max_slope"] == 0.0
    @test r["reachable_cells"] == 36
    @test r["nonfinite"] == 0
end

@testset "render_report names the numbers it measured" begin
    f = TerrainLab.Field(zeros(Float32, 4, 4), zeros(Float32, 4, 4), zeros(Float32, 4, 4), 1.0, (0.0, 0.0), 0.5)
    io = IOBuffer()
    TerrainLab.render_report(TerrainLab.analyse(f; start=(1, 1)), io)
    text = String(take!(io))
    @test occursin("cells", text)
    @test occursin("reachable", text)
    @test occursin("max_grade", text)
end

@testset "analyse reports line-of-sight coverage from the start cell" begin
    f = TerrainLab.Field(zeros(Float32, 6, 6), zeros(Float32, 6, 6), zeros(Float32, 6, 6), 1.0, (0.0, 0.0), 0.5)
    r = TerrainLab.analyse(f; start=(1, 1))
    @test r["visible_fraction"] == 1.0
end

@testset "analyse reports a wall leaves the far side dark" begin
    h = fill(Float32(-10), 5, 5); h[:, 3] .= Float32(0)
    f = TerrainLab.Field(h, zeros(Float32, 5, 5), zeros(Float32, 5, 5), 1.0, (0.0, 0.0), 0.4)
    r = TerrainLab.analyse(f; start=(1, 1))
    @test r["reachable_fraction"] < 1.0
    @test !isempty(r["failures"])
end

@testset "analyse records the thresholds a strict run would fail" begin
    f = TerrainLab.Field(zeros(Float32, 4, 4), zeros(Float32, 4, 4), zeros(Float32, 4, 4), 1.0, (0.0, 0.0), 0.5)
    r = TerrainLab.analyse(f; start=(1, 1), config = Dict{String,Any}("max_slope" => -1.0))
    @test !isempty(r["failures"])
    r = TerrainLab.analyse(f; start=(1, 1))
    @test isempty(r["failures"])
end

@testset "the CLI writes report.md and metrics.json" begin
    mktempdir() do dir
        dump = joinpath(dir, "dump")
        out = joinpath(dir, "out")
        write_fixture(dump)
        cli = joinpath(@__DIR__, "..", "bin", "terrain-lab.jl")
        project = joinpath(@__DIR__, "..")
        cmd = `$(Base.julia_cmd()) --project=$project $cli --dump $dump --out $out`
        @test success(cmd)
        @test isfile(joinpath(out, "report.md"))
        metrics = read(joinpath(out, "metrics.json"), String)
        @test occursin("\"cells\": 64", metrics)
        @test occursin("Terrain Lab", read(joinpath(out, "report.md"), String))
    end
end

@testset "the CLI exits 1 only when --strict and a threshold fails" begin
    mktempdir() do dir
        dump = joinpath(dir, "dump")
        write_fixture(dump; steep = true)
        cli = joinpath(@__DIR__, "..", "bin", "terrain-lab.jl")
        project = joinpath(@__DIR__, "..")
        base = `$(Base.julia_cmd()) --project=$project $cli --dump $dump`
        @test success(`$base --out $(joinpath(dir, "loose"))`)
        @test !success(`$base --out $(joinpath(dir, "strict")) --strict`)
    end
end
