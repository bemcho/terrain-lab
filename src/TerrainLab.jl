"""
    TerrainLab

Read a dumped Bevy terrain field and report what the game's own tests cannot:
slope, drainage, reachability and sightlines, with PNG plots.

The dump format is fixed and shared with the game crate (its `dump_masks` test, `src/world/dump.rs`):
`field.bin` holds three row-major `Float32` planes (`height`, `water`, `road`),
and `meta.json` describes the grid.
"""
module TerrainLab

export Field, cellcount, load_field, write_dump, slope, flow_accumulation, heatmap_matrix, world_axes,
       slope_histogram, nonfinite_count, Reach, reachable, sightline, visible_fraction, Observer, SightGrid, viewshed, viewsheds,
       coverage, load_observers, cell_at,
       Approach, approach_cost, approach_basins, top_approaches, approach, approach_metrics,
       route_length, route_worst_grade, route_road_share,
       particle_swarm, firefly_algorithm, gun_observers, coverage_score, optimize_guns,
       analyse, render_report, render_approach, write_plots, write_viewshed,
       write_approach, write_approaches

include("load.jl")
include("metrics.jl")
include("reach.jl")
include("sight.jl")
include("viewshed.jl")
include("gunlab.jl")
include("approach.jl")
include("report.jl")
include("plots.jl")

end # module
