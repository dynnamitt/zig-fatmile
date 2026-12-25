//! How the trees of a biome grow: how much their branches droop, how their
//! trunks bend, how big they get. The species stay the same; `trees.plant`
//! draws each tree's own pose from its biome's ranges and passes it to the
//! generator (`TreeShape.Pose`).
const std = @import("std");
const Biome = @import("Biomes.zig").Biome;
const Rng = @import("Rng.zig");
const TreeShape = @import("TreeShape.zig");
const Growth = @This();

/// Times the gravity its seed draws (0.1–0.3), from the least to the most: 1 as
/// the seed has it, more hangs the branches, below 0 lifts them. Flora stops at
/// a gravity of -0.5 and 1.5.
droop: [2]f32 = .{ 1, 1 },
/// How far the trunk leans, in degrees.
lean: [2]f32 = .{ 0, 0 },
/// How far it bends, in degrees, to either side first, and in how many bends.
bend: [2]f32 = .{ 0, 0 },
bends: [2]f32 = .{ 2, 2 },
/// How big a tree is next to the one its cell would grow in the cyan biome.
size: f32 = 1,
/// How much air is under its branches at least, as a share of the walker's
/// height; less than 1 lets it wade through them, slower (`Brush`).
air: f32 = 1,

/// Every biome's.
pub const Table = std.enums.EnumArray(Biome, Growth);

// ---- Tuning: change these to change a biome's trees. ----

pub const biomes: Table = .init(.{
    // The trees as they are.
    .cyan = .{},
    .red = .{ .droop = .{ -1, 4 } },
    // The lowest hanging.
    .blue = .{ .droop = .{ 1, 12 }, .air = 0.12 },
    .purple = .{ .lean = .{ 0, 20 }, .bend = .{ 35, 110 }, .bends = .{ 1.5, 5 }, .air = 0.5 },
    .yellow = .{ .size = 0.33, .air = 0.33 },
});

// ---------------------------------------------------------

/// Draws one tree's pose.
/// @param given_up {f32} how far to go back to the plain tree, `0..1`, for a
///   cell where nothing fits otherwise.
pub fn pose(g: Growth, rng: *Rng, given_up: f32) TreeShape.Pose {
    const plain: TreeShape.Pose = .{};
    const side: f32 = if (rng.unit() < 0.5) -1 else 1;
    return .{
        .droop = std.math.lerp(rng.range(g.droop), plain.droop, given_up),
        .lean = std.math.lerp(rng.range(g.lean), plain.lean, given_up),
        .bend = std.math.lerp(side * rng.range(g.bend), plain.bend, given_up),
        .bends = rng.range(g.bends),
    };
}

const testing = std.testing;
const Hex = @import("Hex.zig");

test "poses stay in their biome's ranges, bend both ways, and go back to the plain tree" {
    var it = @constCast(&biomes).iterator();
    while (it.next()) |entry| {
        const g = entry.value.*;
        try testing.expect(g.size > 0 and g.size <= 1 and g.air > 0 and g.air <= 1);
        var sides: [2]usize = @splat(0);
        for (0..50) |i| {
            const cell: Hex = .{ .q = @intCast(i), .r = 3 };
            var rng: Rng = .init(7, cell, 1);
            const p = g.pose(&rng, 0);
            try testing.expect(p.droop >= g.droop[0] and p.droop <= g.droop[1]);
            try testing.expect(p.lean >= g.lean[0] and p.lean <= g.lean[1]);
            try testing.expect(@abs(p.bend) >= g.bend[0] and @abs(p.bend) <= g.bend[1]);
            sides[@intFromBool(p.bend > 0)] += 1;
            rng = .init(7, cell, 1);
            const q = g.pose(&rng, 1);
            for ([3]f32{ 1, 0, 0 }, [_]f32{ q.droop, q.lean, q.bend }) |want, got| try testing.expectApproxEqAbs(want, got, 1e-4);
        }
        if (g.bend[1] > 0) try testing.expect(sides[0] > 10 and sides[1] > 10);
    }
}

test "cyan is the plain tree, blue only hangs and the most and the lowest, yellow stays within a third" {
    var rng: Rng = .init(1, .zero, 1);
    const plain: TreeShape.Pose = .{};
    const cyan = biomes.get(.cyan).pose(&rng, 0);
    try testing.expectEqual([3]f32{ plain.droop, plain.lean, @abs(plain.bend) }, .{ cyan.droop, cyan.lean, @abs(cyan.bend) });
    const red = biomes.get(.red).droop;
    const blue = biomes.get(.blue).droop;
    try testing.expect(blue[0] >= plain.droop and blue[1] > red[1]);
    for (std.enums.values(Biome)) |b| if (b != .blue) try testing.expect(biomes.get(.blue).air < biomes.get(b).air);
    try testing.expect(biomes.get(.yellow).size <= 0.33 * biomes.get(.cyan).size);
}
