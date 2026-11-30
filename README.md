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
- `plots/slope.png`, `plots/drainage.png`, `plots/reach.png`, `plots/sight.png` with `--plots`,
  plus `plots/approach.png` and `plots/approaches.png` with `--approach`.

Options: `--start I,J` (default `1,1`), `--strict`, `--config FILE`,
`--plots`. Without `--strict` the exit code is 0 even when a threshold fails.

The `--start` cell is also the sightline landmark: `sight.png` and the
`visible_fraction` metric report what that one point sees. A multi-landmark
list is not yet implemented.

## Approaches

`--approach X,Z` asks the design question: a target at those world metres has how
many different ways in, and what does each cost.

```bash
julia --project=TerrainLab TerrainLab/bin/terrain-lab.jl \
    --dump target/world-dump/masks --out /tmp/crater --plots \
    --approach 1216.5,348 --top-k 5
```

`report.md` gains `## Approaches to (x, z)`: the reachable area and its share, and
one table row per corridor with its walking length, worst grade, share of road,
and the ground it owns. `metrics.json` gains the same numbers as `approach_*`
keys. `approach.png` is the cost surface (dark near the target, blank where no
walk exists) and `approaches.png` colours the ground by the corridor it feeds
and draws the routes over it.

How it measures:

- `approach_cost` is a Dijkstra over 8 neighbours **from** the target. A step is
  impassable when it climbs more rise per metre of run than the dump's
  `max_grade`, when the water is deeper than `--wade` (default 0.6 m), or when a
  height is not finite. A passable step costs its length times
  `1 + 4 (slope / grade)^2` (1 on the flat, 5 at the grade limit), times
  `--road-factor` (default 0.7) when either end is road.
- `top_approaches` extracts the cheapest walk in from the map border (or from
  `--origins FILE`, `x, z` per line like `--observers`), then adds
  `spread` metres of cost to every cell that walk used and searches again, `k`
  times. Two corridors may share the ground next to the target; a map with one
  gap returns the same gap twice, which is the honest answer.
- `approach_basins` colours the ground by corridor: a cell joins the route its
  own descent reaches within `--reach` metres (default 30) of extra cost, ties to
  the lower route index, and stays uncoloured otherwise. That is a corridor
  assignment, not a watershed — a real gate segmentation is the union-find merge
  tree of the cost field, where components join at saddles.

Read the routes as "from the map border": the cheapest border is almost always the
nearest edge, so a target near an edge gets a fan of near-parallel corridors from
that one edge rather than approaches from different sides. Pass `--origins` with
the entry points a level actually has (the cordon checkpoints, the road's ends)
to ask the question the chapter cares about.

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
