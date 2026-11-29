#!/usr/bin/env julia
#
# Gun placement CLI: compare the game's evenly spaced guns with a swarm-optimised
# row, and write report.md and metrics.json. Exit 2 on a usage error.
#
#   julia --project=TerrainLab TerrainLab/bin/place-guns.jl \
#       --dump DIR --out DIR --algorithm both --samples 32

using TerrainLab

const USAGE = """
usage: place-guns.jl --dump DIR --out DIR [--guns 12] [--x 700] [--z-start Z]
                     [--z-end Z] [--height 9] [--samples 64]
                     [--algorithm pso|firefly|both] [--seed 1]

  --dump       directory holding field.bin and meta.json
  --out        directory for report.md and metrics.json
  --guns       number of guns in the row (default 12)
  --x          world x of the row (default 700)
  --z-start    first z in the search range (default: 20% into the dump's z extent)
  --z-end      last z in the search range (default: 80% into the dump's z extent)
  --height     eye height above the ground, metres (default 9)
  --samples    viewshed grid side; accuracy versus speed (default 64)
  --algorithm  pso, firefly, or both (default pso)
  --seed       swarm seed (default 1)
"""

function parse_args(argv)
    opts = Dict{String,String}()
    value_opts = ("--dump", "--out", "--guns", "--x", "--z-start", "--z-end",
                  "--height", "--samples", "--algorithm", "--seed")
    i = 1
    while i <= length(argv)
        arg = argv[i]
        if arg in value_opts
            i == length(argv) && error("$arg needs a value")
            opts[arg[3:end]] = argv[i + 1]
            i += 1
        else
            error("unknown argument: $arg")
        end
        i += 1
    end
    return opts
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
    opts = try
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

    numbers = try
        (
            guns = parse(Int, get(opts, "guns", "12")),
            x = parse(Float64, get(opts, "x", "700")),
            height = parse(Float64, get(opts, "height", "9")),
            samples = parse(Int, get(opts, "samples", "64")),
            seed = parse(Int, get(opts, "seed", "1")),
        )
    catch err
        println(stderr, err)
        println(stderr, USAGE)
        return 2
    end

    algorithm = get(opts, "algorithm", "pso")
    if !(algorithm in ("pso", "firefly", "both"))
        println(stderr, "unknown algorithm: $algorithm")
        println(stderr, USAGE)
        return 2
    end

    field = load_field(dump)
    rows, cols = cellcount(field)
    z_min = field.origin[2]
    z_max = field.origin[2] + field.spacing * (rows - 1)

    have_start = haskey(opts, "z-start")
    have_end = haskey(opts, "z-end")
    if have_start != have_end
        println(stderr, "--z-start and --z-end must be given together")
        println(stderr, USAGE)
        return 2
    end
    derived = !have_start
    z_start, z_end = if derived
        # The game's guns sit around the middle of the map; the middle 60% of
        # the dump's z extent is the search range when the caller gives none.
        (z_min + 0.2 * (z_max - z_min), z_min + 0.8 * (z_max - z_min))
    else
        try
            (parse(Float64, opts["z-start"]), parse(Float64, opts["z-end"]))
        catch err
            println(stderr, err)
            println(stderr, USAGE)
            return 2
        end
    end
    if z_end <= z_start
        println(stderr, "--z-end must be greater than --z-start")
        println(stderr, USAGE)
        return 2
    end

    even_zs = collect(range(z_start, z_end; length = numbers.guns))
    even_coverage = coverage_score(field, even_zs; x = numbers.x,
                                   height = numbers.height, samples = numbers.samples)

    chosen = algorithm == "both" ? (:pso, :firefly) : (Symbol(algorithm),)
    optimised = Dict{Symbol,Any}()
    for name in chosen
        optimised[name] = optimize_guns(field; algorithm = name, guns = numbers.guns,
                                        x = numbers.x, z_start = z_start, z_end = z_end,
                                        height = numbers.height, samples = numbers.samples,
                                        seed = numbers.seed)
    end

    mkpath(out)
    source = derived ? "middle 60% of the dump's $z_min .. $z_max m z extent" :
                       "given on the command line"
    open(joinpath(out, "report.md"), "w") do io
        println(io, "# Gun placement")
        println(io)
        println(io, "- dump: `", dump, "`")
        println(io, "- guns: ", numbers.guns, " at x = ", numbers.x,
                " m, eye height ", numbers.height, " m")
        println(io, "- z search range: ", z_start, " .. ", z_end, " m (", source, ")")
        println(io, "- viewshed samples: ", numbers.samples, " per side")
        println(io)
        println(io, "## Coverage")
        println(io)
        println(io, "| arrangement | coverage |")
        println(io, "| --- | ---: |")
        println(io, "| even spacing (`range(z_start, z_end; length = guns)`) | ",
                round(even_coverage; digits = 4), " |")
        for name in chosen
            println(io, "| ", name, " | ", round(optimised[name].score; digits = 4), " |")
        end
        println(io)
        println(io, "## Winning z positions")
        for name in chosen
            println(io)
            println(io, "### ", name, " (coverage ",
                    round(optimised[name].score; digits = 4), ")")
            println(io)
            println(io, join(round.(optimised[name].zs; digits = 2), ", "))
        end
    end

    results = Dict{String,Any}(
        "algorithm" => algorithm,
        "even_coverage" => even_coverage,
        "guns" => numbers.guns,
        "height" => numbers.height,
        "samples" => numbers.samples,
        "seed" => numbers.seed,
        "x" => numbers.x,
        "z_derived" => derived,
        "z_end" => z_end,
        "z_start" => z_start,
    )
    for name in chosen
        results["$(name)_coverage"] = optimised[name].score
        results["$(name)_z"] = optimised[name].zs
    end
    write_metrics(joinpath(out, "metrics.json"), results)

    println("even_coverage = ", even_coverage)
    for name in chosen
        println(name, "_coverage = ", optimised[name].score)
        println(name, "_z = ", json_string(optimised[name].zs))
    end

    return 0
end

exit(main(ARGS))
