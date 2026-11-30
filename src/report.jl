"""
Whole-field summary and its Markdown rendering.

Everything in the results dictionary is a plain number, string or tuple so it can
be written to `metrics.json` and diffed between two terrain changes. Thresholds
arrive from the dump (`max_grade`) or from a config passed by the caller; none is
typed here.
"""

"""Nearest-rank percentile of an already sorted vector."""
function _percentile(sorted::Vector{Float64}, p::Float64)
    isempty(sorted) && return 0.0
    index = clamp(ceil(Int, p * length(sorted)), 1, length(sorted))
    return sorted[index]
end

"""
    analyse(f; start, config = Dict())

Measure `f` from `start` (row, column). `config` may override `max_grade`,
`max_slope` and `min_reachable_fraction`; the dump's `max_grade` is the default.
`failures` lists the thresholds a `--strict` run would reject.
"""
function analyse(f::Field; start::Tuple{Int,Int},
                 config::Dict{String,Any} = Dict{String,Any}())
    rows, cols = cellcount(f)
    max_grade = Float64(get(config, "max_grade", f.max_grade))

    finite = Float64[]
    for v in slope(f)
        isfinite(v) && push!(finite, Float64(v))
    end
    sort!(finite)
    max_slope = isempty(finite) ? 0.0 : last(finite)
    p99_slope = _percentile(finite, 0.99)
    steep_fraction = isempty(finite) ? 0.0 : count(>(max_grade), finite) / length(finite)

    accumulation = flow_accumulation(f)
    wet_cells = count(w -> isfinite(w) && w > 0, f.water)
    nonfinite = nonfinite_count(f)
    reach = reachable(f; start = start, grade = max_grade)
    reachable_fraction = rows * cols == 0 ? 0.0 : reach.reached_cells / (rows * cols)
    visible = visible_fraction(f, cell_center(f, start))

    failures = String[]
    slope_threshold = Float64(get(config, "max_slope", max_grade))
    if max_slope > slope_threshold
        push!(failures,
              "max_slope $(round(max_slope; digits = 4)) > " *
              "threshold $(round(slope_threshold; digits = 4))")
    end
    nonfinite > 0 && push!(failures, "nonfinite cells: $nonfinite")
    if haskey(config, "min_reachable_fraction")
        need = Float64(config["min_reachable_fraction"])
        if reachable_fraction < need
            push!(failures,
                  "reachable fraction $(round(reachable_fraction; digits = 4)) < " *
                  "threshold $(round(need; digits = 4))")
        end
    end

    return Dict{String,Any}(
        "cells" => rows * cols,
        "rows" => rows,
        "cols" => cols,
        "spacing" => f.spacing,
        "max_grade" => max_grade,
        "max_slope" => max_slope,
        "p99_slope" => p99_slope,
        "steep_fraction_over_max_grade" => steep_fraction,
        "max_accumulation" => Float64(maximum(accumulation)),
        "wet_cells" => wet_cells,
        "reachable_cells" => reach.reached_cells,
        "reachable_area_m2" => reach.reachable_area,
        "reachable_fraction" => reachable_fraction,
        "visible_fraction" => visible,
        "nonfinite" => nonfinite,
        "start_cell" => start,
        "failures" => failures,
    )
end

_fmt_value(v::Tuple) = join(v, ",")
_fmt_value(v::AbstractFloat) = isfinite(v) ? string(round(v; digits = 6)) : string(v)
_fmt_value(v) = string(v)

"""Write the measured numbers and the threshold verdict as Markdown."""
function render_report(results::Dict{String,Any}, io::IO)
    println(io, "# Terrain Lab report")
    println(io)
    println(io, "| metric | value |")
    println(io, "| --- | --- |")
    for key in ("cells", "rows", "cols", "spacing", "max_grade", "max_slope",
                "p99_slope", "steep_fraction_over_max_grade", "max_accumulation",
                "wet_cells", "reachable_cells", "reachable_area_m2",
                "reachable_fraction", "visible_fraction", "nonfinite", "start_cell")
        haskey(results, key) || continue
        println(io, "| ", key, " | ", _fmt_value(results[key]), " |")
    end
    println(io)
    println(io, "## thresholds")
    println(io)
    println(io, "- max_grade (from the dump): ", results["max_grade"])
    fails = get(results, "failures", String[])
    if isempty(fails)
        println(io, "- strict: pass")
    else
        for failure in fails
            println(io, "- strict failure: ", failure)
        end
    end
    return nothing
end

"""How the seeds for an approach were chosen, in words."""
function _seed_text(mode::AbstractString, count::Int)
    if startswith(mode, "ring")
        parts = split(mode, ":")
        radius = length(parts) == 2 ? tryparse(Float64, parts[2]) : nothing
        radius === nothing && return "a ring around the target, $count on reachable ground"
        return "a ring of $(round(Int, radius)) m around the target, " *
               "$count of its bearings on reachable ground"
    elseif mode == "origins"
        return "$count origins from the origins file"
    end
    return "the map border, $count cells"
end

"""Eight-point compass name for a bearing in degrees."""
function _compass(bearing::Float64)
    names = ("N", "NE", "E", "SE", "S", "SW", "W", "NW")
    return names[mod(round(Int, bearing / 45.0), 8) + 1]
end

"""
    render_approach(results, io)

Append the `## Approaches to (x, z)` section for the approach metrics `analyse`
carries, or nothing when the run had no `--approach` target. Written from the
metrics rather than the field, so `metrics.json` and `report.md` cannot disagree.
"""
function render_approach(results::Dict{String,Any}, io::IO)
    haskey(results, "approach_route_count") || return nothing
    x = round(Int, results["approach_target_x"])
    z = round(Int, results["approach_target_z"])
    requested = get(results, "approach_requested_k", results["approach_route_count"])
    keep_apart = get(results, "approach_keep_apart_m", 0.0)
    println(io)
    println(io, "## Approaches to (", x, ", ", z, ")")
    println(io)
    println(io, "- seeds: ", _seed_text(get(results, "approach_seed_mode", "border"),
                                       get(results, "approach_seed_count", 0)))
    println(io, "- reachable: ", results["approach_reachable_cells"], " cells (",
            round(Int, results["approach_reachable_area_m2"]), " m2), ",
            round(100 * results["approach_reachable_fraction"]; digits = 1),
            " % of the grid")
    println(io, "- corridors: ", results["approach_route_count"], " of ", requested,
            " requested, each at least ", round(Int, keep_apart),
            " m clear of the earlier ones except at the target")

    for index in eachindex(get(results, "approach_duplicate_of", Float64[]))
        share = results["approach_duplicate_lengths_m"][index] == 0 ? 0.0 :
                results["approach_duplicate_shared_m"][index] /
                results["approach_duplicate_lengths_m"][index]
        println(io, "- duplicate: within ", round(Int, keep_apart), " m of route ",
                results["approach_duplicate_of"][index], " for ",
                round(100 * share; digits = 0), " % of its length (not counted)")
    end

    if results["approach_route_count"] == 0
        println(io)
        println(io, "No walk from a seed reaches the target: it is walled off.")
        return nothing
    end

    lengths = results["approach_route_lengths_m"]
    grades = results["approach_route_worst_grades"]
    shares = results["approach_route_road_share"]
    bearings = get(results, "approach_route_bearings", Float64[])
    seeds = get(results, "approach_route_seed_distance_m", Float64[])
    clearances = get(results, "approach_route_clearance_m", Float64[])
    shareds = get(results, "approach_route_shared_m", Float64[])
    cells = results["approach_corridor_cells"]
    fraction = results["approach_corridor_share"]
    println(io)
    println(io, "| route | bearing | seed (m) | length m | worst grade | road share ",
            "| clearance m | shared m | corridor cells | share of reachable |")
    println(io, "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
    for index in eachindex(lengths)
        bearing = isempty(bearings) ? "" :
                  "$(round(Int, bearings[index]))° $(_compass(bearings[index]))"
        println(io, "| ", index,
                " | ", bearing,
                " | ", isempty(seeds) ? "" : round(Int, seeds[index]),
                " | ", round(lengths[index]; digits = 1),
                " | ", round(grades[index]; digits = 3),
                " | ", round(shares[index]; digits = 2),
                " | ", isempty(clearances) || !isfinite(clearances[index]) ? "—" :
                       round(Int, clearances[index]),
                " | ", isempty(shareds) ? "" : round(Int, shareds[index]),
                " | ", cells[index],
                " | ", round(100 * fraction[index]; digits = 1), " % |")
    end
    println(io)

    if length(lengths) < requested
        println(io, "Only ", length(lengths), " distinct way", length(lengths) == 1 ? "" : "s",
                " in of ", requested, " asked for: with ",
                round(Int, keep_apart), " m between corridors, ",
                isempty(get(results, "approach_duplicate_of", Int[])) ?
                    "nothing else here stays clear of " *
                    (length(lengths) == 1 ? "it." : "these.") :
                    "the rest was the same corridor again.")
    else
        println(io, "Each corridor is clear of the earlier ones except where they meet at the",
                " target; clearance is the nearest cell-to-cell distance to an earlier route and",
                " shared is the metres spent within ", round(Int, keep_apart), " m of one.")
    end
    println(io, "Corridors are a corridor assignment, not a watershed: a cell belongs to the",
            " route its own descent joins within `--reach` metres of extra cost, and ground",
            " that feeds no corridor stays unclaimed.")
    return nothing
end
