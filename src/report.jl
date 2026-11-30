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

"""
    render_approach(results, io)

Append the `## Approaches to (x, z)` section for the approach metrics `analyse`
carries, or nothing when the run had no `--approach` target. Written from the
metrics rather than the field, so `metrics.json` and `report.md` cannot disagree.
"""
function render_approach(results::Dict{String,Any}, io::IO)
    haskey(results, "approach_route_count") || return nothing
    println(io)
    println(io, "## Approaches to (", round(Int, results["approach_target_x"]), ", ",
            round(Int, results["approach_target_z"]), ")")
    println(io)
    println(io, "- reachable: ", results["approach_reachable_cells"], " cells (",
            round(Int, results["approach_reachable_area_m2"]), " m2), ",
            round(100 * results["approach_reachable_fraction"]; digits = 1),
            " % of the grid")
    if results["approach_route_count"] == 0
        println(io, "- routes: none — no walk from a seed cell reaches the target")
        return nothing
    end
    println(io, "- routes: ", results["approach_route_count"],
            ", cheapest first, each from a seed cell to the target")
    println(io)
    println(io, "| route | length m | worst grade | road share | corridor cells | share of reachable |")
    println(io, "| --- | --- | --- | --- | --- | --- |")
    lengths = results["approach_route_lengths_m"]
    grades = results["approach_route_worst_grades"]
    shares = results["approach_route_road_share"]
    cells = results["approach_corridor_cells"]
    fraction = results["approach_corridor_share"]
    for index in eachindex(lengths)
        println(io, "| ", index,
                " | ", round(lengths[index]; digits = 1),
                " | ", round(grades[index]; digits = 3),
                " | ", round(shares[index]; digits = 2),
                " | ", cells[index],
                " | ", round(100 * fraction[index]; digits = 1), " % |")
    end
    println(io)
    println(io, "Corridors are a corridor assignment, not a watershed: a cell belongs to the",
            " route its own descent joins within `--reach` metres of extra cost, and ground",
            " that feeds no corridor stays unclaimed. Corridors that share the trunk next",
            " to the target are counted for the lowest-numbered one.")
    return nothing
end
