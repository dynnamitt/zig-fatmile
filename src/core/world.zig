//! The world's generator settings: the one place they're set. All but the
//! game's own, marked so, and `min_height` go to gen-ffi's `ac_chunk`; every
//! other terrain setting is apicult-desigual's `HGridSettings::default()`.
//! gen-ffi's `WORLD` repeats them for its tests and the fixture
//! (`test_data.zig`): change both together.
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

/// Seeds the stones (`stones`): their noise and every random draw. The game's
/// own: it places them itself, and apicult never sees it.
pub const stone_seed: u32 = 271;
/// Seeds the shrooms (`shrooms`): their noise and every random draw. The
/// game's own, like `stone_seed`.
pub const shroom_seed: u32 = 389;
/// Seeds where trees stand (`trees`). The game's own, too; the trees' own
/// seeds are in gen-ffi's `flora.rs`.
pub const tree_seed: u32 = 613;
/// Seeds the clumps within the woods. The game's own, too.
pub const tree_clump_seed: u32 = 713;
/// Seeds where the undergrowth stands (`undergrowth`), and its species' patches,
/// which count up from it. The game's own, too.
pub const undergrowth_seed: u32 = 907;
/// Seeds which biome lies where (`Biomes`). The game's own, too.
pub const biome_seed: u32 = 829;

/// The number that names the world of the seeds above. The menu's Seed page
/// starts on it.
pub const default_seed: u32 = 43;
/// One more than the highest number a player can enter (`SeedEntry`).
pub const seed_count: u32 = 1_000_000;
/// The world behind the title: no player can enter it.
pub const title_seed: u32 = seed_count;

/// Every seed of one world.
pub const Seeds = struct {
    height: u32 = height_seed,
    radius: u32 = radius_seed,
    relief: u32 = relief_seed,
    stone: u32 = stone_seed,
    shroom: u32 = shroom_seed,
    tree: u32 = tree_seed,
    tree_clump: u32 = tree_clump_seed,
    biome: u32 = biome_seed,
    undergrowth: u32 = undergrowth_seed,

    /// The seeds of world `number`: those above, all moved by the same mixed
    /// amount, 0 for `default_seed`. They stay as far apart as they are, which
    /// noises whose octaves count up from their seed need, and the mix keeps
    /// the worlds of neighbouring numbers from sharing octaves.
    pub fn of(number: u32) Seeds {
        const by = mix(number -% default_seed);
        var s: Seeds = .{};
        inline for (@typeInfo(Seeds).@"struct".field_names) |name| @field(s, name) +%= by;
        return s;
    }

    /// MurmurHash3's finalizer: one-to-one, and 0 stays 0.
    fn mix(v: u32) u32 {
        var h = v;
        h ^= h >> 16;
        h *%= 0x85EBCA6B;
        h ^= h >> 13;
        h *%= 0xC2B2AE35;
        return h ^ h >> 16;
    }
};

test "the default number gives the seeds above; others move them all" {
    const std = @import("std");
    try std.testing.expectEqual(Seeds{}, Seeds.of(default_seed));
    for ([_]u32{ 0, default_seed + 1, seed_count - 1, title_seed }) |n| {
        const s: Seeds = .of(n);
        try std.testing.expect(s.height != height_seed);
        try std.testing.expectEqual(tree_seed -% height_seed, s.tree -% s.height);
        // Further from the default's than any noise has octaves.
        try std.testing.expect(@min(s.height -% height_seed, height_seed -% s.height) > 1000);
    }
}

comptime {
    @import("std").debug.assert(min_height <= plain_height and plain_height <= max_height);
}
