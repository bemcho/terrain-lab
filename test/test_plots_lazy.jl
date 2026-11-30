@testset "using TerrainLab does not load CairoMakie" begin
    # A fresh process, so nothing the rest of the suite did can hide the cost.
    project = joinpath(@__DIR__, "..")
    code = "using TerrainLab; " *
           "println(any(m -> occursin(\"CairoMakie\", string(m)), keys(Base.loaded_modules)))"
    output = strip(read(`$(Base.julia_cmd()) --startup-file=no --project=$project -e $code`, String))
    @test output == "false"
end

@testset "ensure_plots is idempotent" begin
    @test !isdefined(TerrainLab, :CairoMakie)
    @test isnothing(TerrainLab.ensure_plots())
    @test TerrainLab.PLOTS_LOADED[]
    @test isdefined(TerrainLab, :CairoMakie)
    # A second call must not include plots.jl again — that would redefine the
    # methods mid-run and error on a const — and it must not error either.
    @test isnothing(Base.invokelatest(TerrainLab.ensure_plots))
    @test TerrainLab.PLOTS_LOADED[]
    @test isdefined(TerrainLab, :CairoMakie)
end
