//! The world's generator settings: the one place they're set. All but
//! `stone_seed` and `shroom_seed` go to apicult-ffi's `ac_chunk`; every other terrain setting
//! is apicult-desigual's `HGridSettings::default()`. apicult-ffi's `WORLD` repeats them for its
//! tests and the fixture (`test_data.zig`): change both together.
pub const chunk_radius: u32 = 6;
pub const height_seed: u32 = 43;
pub const radius_seed: u32 = 137;
/// apicult's `nominal_hex_radius`: centre-to-corner size of a full cell, in metres.
pub const hex_size: f32 = 4;
/// Top of the height noise, in metres.
pub const max_height: f32 = 20;
/// Its bottom: apicult maps the noise to `0..=max_height`, a fixed 0 it
/// takes no setting for, so this one isn't passed to `ac_chunk`. The lowest
/// a dig takes a cell.
pub const min_height: f32 = 0;
/// Seeds the stones (`stones`): their noise and every random draw. The game
/// places them itself; apicult never sees it.
pub const stone_seed: u32 = 271;
/// Seeds the shrooms (`shrooms`): their noise and every random draw. The
/// game's own, like `stone_seed`.
pub const shroom_seed: u32 = 389;
