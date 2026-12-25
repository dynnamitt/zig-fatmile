//! How the trees of a biome grow: how much their branches droop, how their
//! trunks bend, how big they get. The species stay the same; `trees.plant`
//! draws each tree's own pose from its biome's ranges (`drawPose`) and passes it
//! to the generator.
const std = @import("std");
const Biome = @import("Biomes.zig").Biome;
const Rng = @import("Rng.zig");
const TreeShape = @import("TreeShape.zig");
const Growth = @This();

/// What its trees' poses are drawn from; null leaves them as their seeds have them.
pose: ?Poses = null,
/// How big a tree is next to the one its cell would grow in the cyan biome.
size: f32 = 1,
/// How much air is under its branches at least, as a share of the walker's
/// height; less than 1 lets it wade through them, slower (`Brush`).
air: f32 = 1,

/// The ranges of a pose (`TreeShape.Pose`).
pub const Poses = struct {
    /// Times the gravity its seed draws (0.1–0.3), from the least to the most: 1
    /// as the seed has it, more hangs the branches, below 0 lifts them. Flora
    /// stops at a gravity of -0.5 and 1.5.
    droop: [2]f32 = .{ 1, 1 },
    /// How far the trunk leans, in degrees.
    lean: [2]f32 = .{ 0, 0 },
    /// How far it bends, in degrees, to either side first, and in how many bends.
    bend: [2]f32 = .{ 0, 0 },
    bends: [2]f32 = .{ 2, 2 },
};

/// Every biome's.
pub const Table = std.enums.EnumArray(Biome, Growth);

// ---- Tuning: change these to change a biome's trees. ----

pub const biomes: Table = .init(.{
    // The trees as they are.
    .cyan = .{},
    .red = .{ .pose = .{ .droop = .{ -1, 4 } } },
    // The lowest hanging.
    .blue = .{ .pose = .{ .droop = .{ 1, 12 } }, .air = 0.12 },
    .purple = .{ .pose = .{ .lean = .{ 0, 20 }, .bend = .{ 35, 110 }, .bends = .{ 1.5, 5 } }, .air = 0.5 },
    .yellow = .{ .size = 0.33, .air = 0.33 },
});

// ---------------------------------------------------------

/// Draws one tree's pose, or null for none.
/// @param given_up {f32} how far to go back to the plain tree, `0..1`, for a
///   cell where nothing fits otherwise.
pub fn drawPose(g: Growth, rng: *Rng, given_up: f32) ?TreeShape.Pose {
    const from = g.pose orelse return null;
    if (given_up >= 1) return null;
    const side: f32 = if (rng.unit() < 0.5) -1 else 1;
    return .{
        .droop = std.math.lerp(rng.range(from.droop), 1, given_up),
        .lean = std.math.lerp(rng.range(from.lean), 0, given_up),
        .bend = std.math.lerp(side * rng.range(from.bend), 0, given_up),
        .bends = rng.range(from.bends),
    };
}

const testing = std.testing;

test "poses stay in their biome's ranges, bend both ways, and go back to the plain tree" {
    for (std.enums.values(Biome)) |b| {
        const g = biomes.get(b);
        try testing.expect(g.size > 0 and g.size <= 1 and g.air > 0 and g.air <= 1);
        const from = g.pose orelse continue;
        var sides: [2]usize = @splat(0);
        for (0..50) |i| {
            var rng: Rng = .init(7, .{ .q = @intCast(i), .r = 3 }, 1);
            const again = rng;
            const p = g.drawPose(&rng, 0).?;
            try testing.expect(p.droop >= from.droop[0] and p.droop <= from.droop[1]);
            try testing.expect(p.lean >= from.lean[0] and p.lean <= from.lean[1]);
            try testing.expect(@abs(p.bend) >= from.bend[0] and @abs(p.bend) <= from.bend[1]);
            sides[@intFromBool(p.bend > 0)] += 1;
            rng = again;
            const half = g.drawPose(&rng, 0.5).?;
            for ([_]f32{ half.droop, half.lean, half.bend }, [_]f32{ (p.droop + 1) / 2, p.lean / 2, p.bend / 2 }) |got, want| try testing.expectApproxEqAbs(want, got, 1e-4);
            try testing.expectEqual(null, g.drawPose(&rng, 1));
        }
        if (from.bend[1] > 0) try testing.expect(sides[0] > 10 and sides[1] > 10);
    }
}

test "cyan is the plain tree, blue only hangs and the most and the lowest, yellow stays within a third" {
    try testing.expectEqual(Growth{}, biomes.get(.cyan));
    const red = biomes.get(.red).pose.?.droop;
    const blue = biomes.get(.blue).pose.?.droop;
    try testing.expect(blue[0] >= 1 and blue[1] > red[1]);
    for (std.enums.values(Biome)) |b| if (b != .blue) try testing.expect(biomes.get(.blue).air < biomes.get(b).air);
    try testing.expect(biomes.get(.yellow).size <= 0.33);
}
