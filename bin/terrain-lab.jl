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
  --plots   also write plots/{slope,drainage,reach,sight}.png (and coverage.png with --observers)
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
        elseif arg in ("--dump", "--out", "--start", "--config", "--observers")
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

    mkpath(out)
    open(joinpath(out, "report.md"), "w") do io
        render_report(results, io)
    end
    write_metrics(joinpath(out, "metrics.json"), results)

    if haskey(opts, "observers")
        observers = load_observers(opts["observers"])
        if isempty(observers)
            println(stderr, "warning: no observers in ", opts["observers"])
        else
            seen = coverage([viewshed(field, observer) for observer in observers])
            println("observers = ", length(observers))
            println("coverage_fraction = ", visible_fraction(seen))
            if plots
                println("plot = ", write_viewshed(seen, joinpath(out, "plots")))
            end
        end
    end

    if plots
        for path in write_plots(field, joinpath(out, "plots"); start = start)
            println("plot = ", path)
        end
    end

    for key in sort(collect(keys(results)))
        println(key, " = ", json_string(results[key]))
    end

    return strict && !isempty(results["failures"]) ? 1 : 0
end

exit(main(ARGS))
