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

1. Copy `TerrainLab/rust/dump_terrain.rs` to `src/world/dump_terrain.rs` in
   `roadside-picnic-overwatch`.
2. Add `mod dump_terrain;` to `src/world/mod.rs`.
3. Run:

```bash
cargo test --release dump_terrain -- --ignored --nocapture
```

The dump lands in `target/terrain-lab/`: `field.bin` (three row-major
little-endian `f32` planes — mesh height, water depth, road mask) and
`meta.json` (`spacing`, `origin_x`, `origin_z`, `dim_x`, `dim_z`, `half_size`,
`max_grade`). Override the 2 m grid with `TERRAIN_LAB_SPACING=4`.

The file is shipped here rather than added to the crate so the game repo is
never written by this tool.

## Analyse

```bash
julia --project=TerrainLab TerrainLab/bin/terrain-lab.jl \
    --dump target/terrain-lab --out /tmp/terrain-lab --plots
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
