"""
    TerrainLab

Read a dumped Bevy terrain field and report what the game's own tests cannot:
slope, drainage, reachability and sightlines, with PNG plots.

The dump format is fixed and shared with the game crate (its `dump_masks` test, `src/world/dump.rs`):
`field.bin` holds three row-major `Float32` planes (`height`, `water`, `road`),
and `meta.json` describes the grid.

Plotting is opt-in and lives outside this module's load path: `src/plots.jl`
imports `CairoMakie` (seconds of load time, ~1 GB installed) and is included only
when `ensure_plots()` is called, so a report-only run never pays for it.
"""
module TerrainLab

export Field, cellcount, load_field, write_dump, slope, flow_accumulation, heatmap_matrix, world_axes,
       slope_histogram, nonfinite_count, Reach, reachable, sightline, visible_fraction, Observer, SightGrid, viewshed, viewsheds,
       coverage, load_observers, cell_at,
       Approach, approach_cost, approach_basins, top_approaches, approach, approach_metrics,
       route_length, route_worst_grade, route_road_share,
       particle_swarm, firefly_algorithm, gun_observers, coverage_score, optimize_guns,
       analyse, render_report, render_approach, write_plots, write_viewshed,
       write_approach, write_approaches, ensure_plots

include("load.jl")
include("metrics.jl")
include("reach.jl")
include("sight.jl")
include("viewshed.jl")
include("gunlab.jl")
include("approach.jl")
include("report.jl")

"""Whether `src/plots.jl` has been included yet."""
const PLOTS_LOADED = Ref(false)

"""
    ensure_plots() -> Nothing

Include `src/plots.jl` once, which defines `write_plots`, `write_viewshed`,
`write_approach`, `write_approaches`, `heatmap_matrix` and `world_axes`, and
pulls in `CairoMakie`. Call it from a context that can take the load time — the
CLI does this only for `--plots` — and then reach the methods through
`Base.invokelatest`, because the methods it defines are newer than the caller's
world age. Calling it again is a no-op.
"""
function ensure_plots()
    PLOTS_LOADED[] && return nothing
    Base.include(@__MODULE__, joinpath(@__DIR__, "plots.jl"))
    PLOTS_LOADED[] = true
    return nothing
end

# The plotting functions are declared here so the exports resolve without paying
# for `CairoMakie`; `src/plots.jl` adds the methods when `ensure_plots()` includes it.
function write_plots end
function write_viewshed end
function write_approach end
function write_approaches end
function heatmap_matrix end
function world_axes end

end # module
