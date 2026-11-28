"""
Synthetic dumps for CLI tests: no game checkout, no fixture files on disk.
"""

"""Write a dump under `dir`. `steep = true` gives a 1:1 ramp against a 0.3 grade."""
function write_fixture(dir::AbstractString; steep::Bool = false, side::Int = 8)
    heights = steep ? Float32[i for i in 1:side, _ in 1:side] : zeros(Float32, side, side)
    f = TerrainLab.Field(
        heights, zeros(Float32, side, side), zeros(Float32, side, side),
        1.0, (0.0, 0.0), steep ? 0.3 : 0.5,
    )
    TerrainLab.write_dump(dir, f)
    return dir
end
