//! The world's generator settings: the one place they're set. All but
//! `stone_seed`, `shroom_seed`, `tree_seed` and `tree_clump_seed` go to
//! gen-ffi's `ac_chunk`; every other terrain setting is apicult-desigual's `HGridSettings::default()`. gen-ffi's `WORLD` repeats them for its
//! tests and the fixture (`test_data.zig`): change both together.
pub const chunk_radius: u32 = 6;
pub const height_seed: u32 = 43;
pub const radius_seed: u32 = 137;
/// apicult's `nominal_hex_radius`: centre-to-corner size of a full cell, in metres.
pub const hex_size: f32 = 4;
/// Top of the height noise, in metres: what the mountains reach, where the
/// relief noise is highest.
pub const max_height: f32 = 36;
/// Top of the height noise where the relief noise is lowest: the plains.
/// Per cell apicult maps the height noise to `0..=peak`, `peak` running from
/// this to `max_height` with the relief noise (`Relief`, apicult-desigual-rs#51).
pub const plain_height: f32 = 4;
/// The relief noise (mountains vs plains): its seed, its scale (metres per
/// noise unit, about 6× the height noise's 50 m, so a mountain range spans
/// several hundred metres) and its octaves (one: more blur plains and
/// mountains together).
pub const relief_seed: u32 = 59;
pub const relief_scale: f32 = 300;
pub const relief_octaves: u32 = 1;
/// The height noise's bottom: apicult maps it to `0..=peak`, a fixed 0 it
/// takes no setting for, so this one isn't passed to `ac_chunk`. The lowest
/// a dig takes a cell.
pub const min_height: f32 = 0;

/// Seeds the stones (`stones`): their noise and every random draw. The game
/// places them itself; apicult never sees it.
pub const stone_seed: u32 = 271;
/// Seeds the shrooms (`shrooms`): their noise and every random draw. The
/// game's own, like `stone_seed`.
pub const shroom_seed: u32 = 389;
/// Seeds where trees stand (`trees`). The game's own, too; the trees' own
/// seeds are in gen-ffi's `flora.rs`.
pub const tree_seed: u32 = 613;
/// Seeds the clumps within the woods.
pub const tree_clump_seed: u32 = 713;

comptime {
    @import("std").debug.assert(min_height <= plain_height and plain_height <= max_height);
}
