# TerrainLab

Read a terrain field dumped from the *Roadside Picnic* Bevy game and report what
the game's own tests cannot: slope distribution, drainage, reachability, and
Markdown/PNG summaries a human can judge in seconds.

It is read-only over the dump and never writes into the game checkout.

## Requirements

- Julia **1.13.4** (tested; newer 1.x should work).
- `CairoMakie` is declared in `Project.toml`; the first `--plots` run installs
  and precompiles it (a few minutes, ~1 GB). Everything else is stdlib-only.

## Install

```bash
cd ~/Projects/Hobby/julia-projects
julia --project=TerrainLab -e 'using Pkg; Pkg.instantiate()'
```

## Dump the world (game side, once per terrain change)

The game owns its dumps (`src/dump.rs`, `src/world/dump.rs`). From the
`roadside-picnic-overwatch` checkout:

```bash
cargo test --release dump_masks -- --ignored --nocapture
```

The dump lands in `target/world-dump/masks/`: `field.bin` (three row-major
little-endian `f32` planes — mesh height, water depth, road mask) and
`meta.json` (`spacing`, `origin_x`, `origin_z`, `dim_x`, `dim_z`, `half_size`,
`max_grade`, plus `source`: the commit it was dumped from). Beside them,
`masks.bin` holds the placement masks named in `meta.json`'s `mask_planes`
(`base_mask`, `canopy_wood`, `site_clearance`) on the same grid; this tool
reads only `field.bin`. Override the 2 m grid with `WORLD_DUMP_SPACING=4` and
the directory with `WORLD_DUMP_DIR`.

`dump_turrets` writes `target/world-dump/turrets.csv` (one row per Perimeter
gun, under a `# source` line and a header; `x`, `z` and `muzzle_above_ground_m`
make an `--observers` list: `awk -F, 'NR>2{print $3","$4","$9}' turrets.csv`;
the twelve guns see 29.8 % of the map at c1a01b4) and `dump_routes`
writes `routes.json` (every driven route and its movers' footprints);
`cargo test --release dump_ -- --ignored` writes all three.

## Analyse

```bash
julia --project=TerrainLab TerrainLab/bin/terrain-lab.jl \
    --dump target/world-dump/masks --out /tmp/terrain-lab --plots
```

Outputs, outside the game repo:

- `report.md` — the measured numbers and the threshold verdict;
- `metrics.json` — the same numbers, for diffing two runs;
- `plots/slope.png`, `plots/drainage.png`, `plots/reach.png`, `plots/sight.png` with `--plots`.

Options: `--start I,J` (default `1,1`), `--strict`, `--config FILE`,
`--plots`. Without `--strict` the exit code is 0 even when a threshold fails.

The `--start` cell is also the sightline landmark: `sight.png` and the
`visible_fraction` metric report what that one point sees. A multi-landmark
list is not yet implemented.

## Thresholds

No runtime threshold is hardcoded in Julia. Values come from the dump's
`meta.json` or from a config file:

- `max_grade` — from `meta.json`, the game's own mobility limit;
- `max_slope`, `min_reachable_fraction` — optional config overrides.

The CLI reads `--config FILE`, or `DIR/config.json` beside the dump if present.
`--strict` then exits 1 when `max_slope` exceeds its threshold (default
`max_grade`), any height is non-finite, or the reachable fraction falls below
`min_reachable_fraction`.

## Gun placement

`bin/place-guns.jl` searches for a row of gun positions that sees as much of the
map as possible. It compares the game's evenly spaced row,
`range(z_start, z_end; length = guns)`, with a row found by one of two swarm
recipes from Brownlee's *Clever Algorithms* (Ch.6): particle swarm (`pso`) and
firefly (`firefly`), or both. The optimised quantity is the coverage fraction:
the share of the sampled grid covered by the union of every gun's viewshed.

```bash
julia --project=TerrainLab TerrainLab/bin/place-guns.jl \
    --dump target/world-dump/masks --out /tmp/guns --algorithm both
```

Options: `--guns`, `--x`, `--z-start`, `--z-end`, `--height`, `--samples`,
`--algorithm`, `--seed`. With no z bounds it uses the middle 60% of the dump's z
extent and says so in the report. One coverage evaluation costs about 71 ms at
32 samples a side and 297 ms at 64 on twelve threads, so `--samples` trades
accuracy for search time.

## Threads

`--observers` spreads the viewsheds over `Threads.nthreads()` (twelve observers at
256 samples a side: 19 s on one thread, under 3 s on twelve). Start Julia with
`-t auto` or `JULIA_NUM_THREADS=12` to use the cores; the results are
byte-identical either way, because every observer is placed back by index.

## Tests

```bash
cd ~/Projects/Hobby/julia-projects
julia --project=TerrainLab TerrainLab/test/runtests.jl
```

The tests use a synthetic dump written by the Julia side, so they never need
the game checkout.
