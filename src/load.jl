"""
A sampled terrain field: three aligned grids plus the grid geometry.

`height` is the ground the game walks and drives on, `water` the water depth,
`road` the road mask in `0..1`. All three are `rows × cols` with row 1 at
`origin` and each step `spacing` metres along +x (columns) and +z (rows).
"""
struct Field
    height::Matrix{Float32}
    water::Matrix{Float32}
    road::Matrix{Float32}
    spacing::Float64
    origin::Tuple{Float64,Float64}
    max_grade::Float64
end

"""Grid size as `(rows, cols)`."""
cellcount(f::Field) = size(f.height)

const PLANES = (:height, :water, :road)

"""
    write_dump(dir, f)

Write `field.bin` and `meta.json` in the shared format. The game crate writes the
same layout; this exists so tests and synthetic fixtures need no game checkout.
"""
function write_dump(dir::AbstractString, f::Field)
    mkpath(dir)
    rows, cols = cellcount(f)
    open(joinpath(dir, "field.bin"), "w") do io
        for plane in (f.height, f.water, f.road)
            # Julia stores columns first; transposing makes the written order
            # row-major, which is what the Rust side produces.
            write(io, permutedims(plane))
        end
    end
    open(joinpath(dir, "meta.json"), "w") do io
        print(io, "{\n")
        print(io, "  \"spacing\": ", f.spacing, ",\n")
        print(io, "  \"origin_x\": ", f.origin[1], ",\n")
        print(io, "  \"origin_z\": ", f.origin[2], ",\n")
        print(io, "  \"dim_x\": ", cols, ",\n")
        print(io, "  \"dim_z\": ", rows, ",\n")
        print(io, "  \"max_grade\": ", f.max_grade, "\n")
        print(io, "}\n")
    end
    return nothing
end

# The metadata is a flat object of numbers and is written by two programs we own,
# so a key lookup beats pulling in a JSON dependency for the one file that needs it.
function _meta_number(text::AbstractString, key::AbstractString)
    m = match(Regex("\"" * key * "\"\\s*:\\s*(-?[0-9][0-9eE+.\\-]*)"), text)
    m === nothing && throw(ErrorException("meta.json is missing \"$key\""))
    return parse(Float64, m.captures[1])
end

"""
    load_field(dir) -> Field

Read a dump directory. Throws when `field.bin` does not match the grid that
`meta.json` describes, naming the expected and actual byte counts: a silently
short read would show up later as a wrong world.
"""
function load_field(dir::AbstractString)
    meta = read(joinpath(dir, "meta.json"), String)
    spacing = _meta_number(meta, "spacing")
    origin_x = _meta_number(meta, "origin_x")
    origin_z = _meta_number(meta, "origin_z")
    dim_x = Int(_meta_number(meta, "dim_x"))
    dim_z = Int(_meta_number(meta, "dim_z"))
    max_grade = _meta_number(meta, "max_grade")

    path = joinpath(dir, "field.bin")
    cells = dim_x * dim_z
    expected = 3 * cells * sizeof(Float32)
    actual = filesize(path)
    if actual != expected
        throw(ErrorException(
            "field.bin has $actual bytes, but the grid in meta.json " *
            "($dim_x x $dim_z, three Float32 planes) needs $expected",
        ))
    end

    raw = read(path)
    values = reinterpret(Float32, raw)
    planes = Vector{Matrix{Float32}}(undef, 3)
    for (i, _) in enumerate(PLANES)
        chunk = @view values[(i - 1) * cells + 1:(i * cells)]
        planes[i] = permutedims(reshape(collect(chunk), dim_x, dim_z))
    end
    return Field(
        planes[1], planes[2], planes[3],
        spacing, (origin_x, origin_z), max_grade,
    )
end
