#!/usr/bin/env julia
#
# Terrain Lab CLI: read a dumped Bevy terrain field, write report.md and
# metrics.json, and exit non-zero only for thresholds the caller opts into.
#
#   julia --project=TerrainLab TerrainLab/bin/terrain-lab.jl \
#       --dump DIR --out DIR [--start I,J] [--strict] [--config FILE] [--plots]

using TerrainLab

const USAGE = """
usage: terrain-lab.jl --dump DIR --out DIR [--start I,J] [--strict] [--config FILE] [--plots]

  --dump    directory holding field.bin and meta.json
  --out     directory for report.md and metrics.json
  --start   start cell as row,col (default 1,1)
  --strict  exit 1 when a configured threshold is exceeded
  --config  JSON numbers overriding max_grade, max_slope,
            min_reachable_fraction (default: DIR/config.json if present)
  --observers FILE  x, z[, eye height] per line; adds a coverage view over all of them
  --approach X,Z    world metres; reports every distinct approach to that place
  --top-k N  corridors to extract for --approach (default 5)
  --keep-apart M   how clear of each other the corridors must stay (default 80 m)
  --seed-from S    where the corridors start: ring:R around the target at R metres
                   (default ring:600), or border for the old map-edge seeding
  --origins FILE    x, z per line, same format as --observers: approach only from these
  --wade M   deepest water a walker crosses (default 0.6 m)
  --road-factor F   cost multiplier on road cells (default 0.7)
  --reach M  extra cost a cell may give up to join a corridor (default 30 m)
  --plots   also write plots/{slope,drainage,reach,sight}.png (and coverage.png with --observers,
            approach.png and approaches.png with --approach)
"""

function parse_args(argv)
    opts = Dict{String,String}()
    strict = false
    plots = false
    i = 1
    while i <= length(argv)
        arg = argv[i]
        if arg == "--strict"
            strict = true
        elseif arg == "--plots"
            plots = true
        elseif arg in ("--dump", "--out", "--start", "--config", "--observers", "--approach",
                       "--top-k", "--origins", "--wade", "--road-factor", "--reach",
                       "--keep-apart", "--seed-from")
            i == length(argv) && error("$arg needs a value")
            opts[arg[3:end]] = argv[i + 1]
            i += 1
        else
            error("unknown argument: $arg")
        end
        i += 1
    end
    return opts, strict, plots
end

# The config file is a flat object of numbers, like meta.json; a key scan keeps
# the tool stdlib-only.
function read_config(path::AbstractString)
    config = Dict{String,Any}()
    isfile(path) || return config
    text = read(path, String)
    for key in ("max_grade", "max_slope", "min_reachable_fraction")
        m = match(Regex("\"" * key * "\"\\s*:\\s*(-?[0-9][0-9eE+.\\-]*)"), text)
        m === nothing || (config[key] = parse(Float64, m.captures[1]))
    end
    return config
end

function json_string(v)
    if v isa AbstractString
        escaped = replace(v, '\\' => "\\\\", '"' => "\\\"")
        return "\"" * escaped * "\""
    elseif v isa Bool
        return v ? "true" : "false"
    elseif v isa Integer
        return string(v)
    elseif v isa AbstractFloat
        return isfinite(v) ? string(v) : "null"
    elseif v isa Tuple || v isa AbstractVector
        return "[" * join((json_string(x) for x in v), ", ") * "]"
    else
        return "null"
    end
end

function write_metrics(path::AbstractString, results::Dict{String,Any})
    open(path, "w") do io
        println(io, "{")
        ordered = sort(collect(keys(results)))
        for (n, key) in enumerate(ordered)
            print(io, "  ", json_string(key), ": ", json_string(results[key]))
            n == length(ordered) || print(io, ",")
            println(io)
        end
        println(io, "}")
    end
    return nothing
end

"""`ring:R` gives the radius R; `border` gives `nothing`, meaning the map border."""
function seed_ring(text::AbstractString)
    text = strip(text)
    text == "border" && return nothing
    matched = match(r"^ring:\s*([0-9.]+)$", text)
    matched === nothing && error("--seed-from needs ring:R or border, not $text")
    radius = tryparse(Float64, matched.captures[1])
    (radius === nothing || radius <= 0) && error("--seed-from needs a positive radius")
    return radius
end

"""A numeric option, parsed as `T`, or `default` when the caller did not pass it."""
function number_option(opts, name::AbstractString, default, ::Type{T}) where {T}
    haskey(opts, name) || return T(default)
    value = tryparse(T, opts[name])
    value === nothing && error("--$name needs a number, not $(opts[name])")
    return value
end

function main(argv)
    opts, strict, plots = try
        parse_args(argv)
    catch err
        println(stderr, err)
        println(stderr, USAGE)
        return 2
    end

    dump = get(opts, "dump", nothing)
    out = get(opts, "out", nothing)
    if dump === nothing || out === nothing
        println(stderr, USAGE)
        return 2
    end

    start = if haskey(opts, "start")
        parts = parse.(Int, split(opts["start"], ","))
        length(parts) == 2 || error("--start needs row,col")
        (parts[1], parts[2])
    else
        (1, 1)
    end

    field = load_field(dump)
    config = read_config(get(opts, "config", joinpath(dump, "config.json")))
    results = analyse(field; start = start, config = config)

    found = nothing   # the Approach, when --approach asks for one
    if haskey(opts, "approach")
        parts = split(opts["approach"], ",")
        length(parts) == 2 || error("--approach needs x,z in world metres")
        x = tryparse(Float64, strip(parts[1]))
        z = tryparse(Float64, strip(parts[2]))
        (x === nothing || z === nothing) && error("--approach needs x,z in world metres")
        target = cell_at(field, x, z)
        # --origins is an explicit override of --seed-from.
        seeds = if haskey(opts, "origins")
            origins = load_observers(opts["origins"])
            isempty(origins) && println(stderr, "warning: no origins in ", opts["origins"])
            [cell_at(field, observer.x, observer.z) for observer in origins]
        else
            nothing
        end
        ring = if seeds !== nothing
            nothing
        elseif haskey(opts, "seed-from")
            seed_ring(opts["seed-from"])
        else
            600.0     # the default: a ring around the target, where players come from
        end
        found = approach(field; target = target, k = number_option(opts, "top-k", 5, Int),
                         keep_apart = number_option(opts, "keep-apart", 80.0, Float64),
                         reach = number_option(opts, "reach", 30.0, Float64),
                         wade = number_option(opts, "wade", 0.6, Float64),
                         road_factor = number_option(opts, "road-factor", 0.7, Float64),
                         seeds = seeds, ring = ring)
        merge!(results, approach_metrics(field, found))
    end

    mkpath(out)
    open(joinpath(out, "report.md"), "w") do io
        render_report(results, io)
        render_approach(results, io)
    end
    write_metrics(joinpath(out, "metrics.json"), results)

    if haskey(opts, "observers")
        observers = load_observers(opts["observers"])
        if isempty(observers)
            println(stderr, "warning: no observers in ", opts["observers"])
        else
            seen = coverage(viewsheds(field, observers))
            println("observers = ", length(observers))
            println("coverage_fraction = ", visible_fraction(seen))
            if plots
                ensure_plots()
                println("plot = ", Base.invokelatest(write_viewshed, seen, joinpath(out, "plots")))
            end
        end
    end

    if plots
        ensure_plots()
        for path in Base.invokelatest(write_plots, field, joinpath(out, "plots"); start = start)
            println("plot = ", path)
        end
        if found !== nothing
            println("plot = ", Base.invokelatest(write_approach, field, found, joinpath(out, "plots")))
            println("plot = ", Base.invokelatest(write_approaches, field, found, joinpath(out, "plots")))
        end
    end

    for key in sort(collect(keys(results)))
        println(key, " = ", json_string(results[key]))
    end

    return strict && !isempty(results["failures"]) ? 1 : 0
end

exit(main(ARGS))
