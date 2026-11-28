//! Dump the terrain field for the Julia Terrain Lab.
//!
//! To use this file:
//!   1. copy it to `src/world/dump_terrain.rs`;
//!   2. add `mod dump_terrain;` to `src/world/mod.rs`, beside the other `mod` lines;
//!   3. run `cargo test --release dump_terrain -- --ignored --nocapture`.
//!
//! The dump lands in `target/terrain-lab/`: `field.bin` (three row-major
//! little-endian `f32` planes — mesh height, water depth, road mask) and
//! `meta.json`. Set `TERRAIN_LAB_SPACING` to override the 2 m grid.
//!
//! Read it with:
//!   julia --project=TerrainLab TerrainLab/bin/terrain-lab.jl \
//!       --dump target/terrain-lab --out /tmp/terrain-lab --plots
#![cfg(test)]

use std::fs;
use std::io::Write;
use std::path::PathBuf;

use bevy::prelude::*;

use super::terrain::{HALF_SIZE, SPACING, Terrain};

/// Keep in step with `player::orders::ON_FOOT.max_grade`. That module is private
/// to `player`, and this file ships as a test-only module, so it cannot borrow
/// the constant; the value travels to Julia in `meta.json`.
const MAX_GRADE: f32 = 1.0;

fn spacing_from_env() -> f32 {
    std::env::var("TERRAIN_LAB_SPACING")
        .ok()
        .and_then(|value| value.parse().ok())
        .filter(|spacing: &f32| *spacing > 0.0)
        .unwrap_or(SPACING)
}

#[test]
#[ignore = "writes a terrain dump for the Julia Terrain Lab"]
fn dump_terrain() {
    let terrain = Terrain::new();
    let spacing = spacing_from_env();
    let cells = (2.0 * HALF_SIZE / spacing).round() as usize + 1;
    let origin = -HALF_SIZE;
    let out = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("target/terrain-lab");
    fs::create_dir_all(&out).expect("create the dump directory");

    let count = cells * cells;
    let mut height = Vec::with_capacity(count);
    let mut water = Vec::with_capacity(count);
    let mut road = Vec::with_capacity(count);
    for row in 0..cells {
        let z = origin + row as f32 * spacing;
        for column in 0..cells {
            let x = origin + column as f32 * spacing;
            height.push(terrain.mesh_height_at(Vec2::new(x, z)));
            water.push(terrain.water_depth_at(x, z));
            road.push(terrain.road_mask(x, z));
        }
    }

    let mut binary = Vec::with_capacity(3 * count * 4);
    for plane in [&height, &water, &road] {
        for value in plane {
            binary.extend_from_slice(&value.to_le_bytes());
        }
    }
    fs::write(out.join("field.bin"), &binary).expect("write field.bin");

    let meta = format!(
        "{{\n  \"spacing\": {spacing},\n  \"origin_x\": {origin},\n  \
         \"origin_z\": {origin},\n  \"dim_x\": {cells},\n  \"dim_z\": {cells},\n  \
         \"half_size\": {HALF_SIZE},\n  \"max_grade\": {MAX_GRADE}\n}}\n"
    );
    let mut file = fs::File::create(out.join("meta.json")).expect("create meta.json");
    file.write_all(meta.as_bytes()).expect("write meta.json");

    println!(
        "wrote {count} cells at {spacing} m spacing to {}",
        out.display()
    );
}
