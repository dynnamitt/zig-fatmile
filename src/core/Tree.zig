//! One tree: a grown shape (`TreeShape`), scaled so its trunk fits its
//! cell's hex top, and turned by whole sixths, so the
//! six-sided trunk stays parallel to the hex. Placed by `trees`, drawn by
//! `tree_mesh`; a component as it is.
const std = @import("std");
const Blocker = @import("Blockers.zig").Blocker;
const Hex = @import("Hex.zig");
const TreeShape = @import("TreeShape.zig");
const Vec3 = @import("vec.zig").Vec3;
const Tree = @This();

/// Turns a tree can take, a sixth of a circle apart.
pub const turns = 6;
const h = Hex.half_sqrt_3;
/// Each turn's cosine and sine.
const turn_cos_sin = [turns][2]f32{ .{ 1, 0 }, .{ 0.5, h }, .{ -0.5, h }, .{ -1, 0 }, .{ -0.5, -h }, .{ 0.5, -h } };

/// The cell whose hex top the trunk stands on.
cell: Hex,
/// Sixths of a circle it is turned by, below `turns`.
turn: u8,
/// The trunk's foot: the middle of the hex top.
base: Vec3,
/// The trunk's radius at its foot (centre to corner), m; the tree's scale.
radius: f32,
/// How far up the bare trunk goes over its foot, m.
trunk_height: f32,
/// The bare trunk's stretches (`TreeShape.trunk`), in trunk radii.
trunk: [TreeShape.n_sections]TreeShape.Section = @splat(.{}),
/// How much light it takes: each tree differs a little.
shade: f32,

/// A point of its shape (in trunk radii) in the world.
pub fn toWorld(t: Tree, p: Vec3) Vec3 {
    const c, const s = turn_cos_sin[t.turn];
    return t.base.add((Vec3{ .x = p.x * c - p.z * s, .y = p.y, .z = p.x * s + p.z * c }).scale(t.radius));
}

/// What stops the walker and the aim ray: its bare trunk, up to `trunk_height`,
/// a cylinder for each stretch of it, so a bent one stops them where it is.
pub fn blockers(t: Tree) [TreeShape.n_sections]Blocker {
    var out: [TreeShape.n_sections]Blocker = undefined;
    const high = t.trunk_height / TreeShape.n_sections;
    for (&out, t.trunk, 0..) |*b, section, k| {
        const at = t.toWorld(.{ .x = section.x, .y = 0, .z = section.z });
        const lo = t.base.y + high * @as(f32, @floatFromInt(k));
        b.* = .{ .x = at.x, .z = at.z, .r = section.r * t.radius, .lo = lo, .hi = lo + high };
    }
    return out;
}

/// How far along a ray its trunk is first met, or null.
/// @param origin {Vec3} where the ray starts.
/// @param dir {Vec3} its direction, unit length.
pub fn hitAlong(t: Tree, origin: Vec3, dir: Vec3) ?f32 {
    var first: ?f32 = null;
    for (t.blockers()) |b| {
        const d = b.hitAlong(origin, dir) orelse continue;
        first = @min(first orelse d, d);
    }
    return first;
}

/// A tree of trunk `radius` at `x`, `z` on level ground at 0, for tests.
pub fn forTest(x: f32, z: f32, radius: f32) Tree {
    return .{ .cell = .fromWorld(x, z, 4), .turn = 0, .base = .{ .x = x, .y = 0, .z = z }, .radius = radius, .trunk_height = 3 * radius, .shade = 1 };
}

const testing = std.testing;

test "toWorld scales, turns by sixths about the trunk, and moves" {
    var t = forTest(10, -4, 2);
    t.base.y = 3;
    const p: Vec3 = .{ .x = 1, .y = 2, .z = 0 };
    for (0..turns) |k| {
        t.turn = @intCast(k);
        const a = std.math.tau / 6.0 * @as(f32, @floatFromInt(k));
        const w = t.toWorld(p);
        try testing.expectApproxEqAbs(10 + 2 * @cos(a), w.x, 1e-5);
        try testing.expectApproxEqAbs(7, w.y, 1e-5);
        try testing.expectApproxEqAbs(-4 + 2 * @sin(a), w.z, 1e-5);
    }
}

test "hitAlong: the trunk, not the air beside or above it" {
    const t = forTest(0, 0, 1.2);
    const level: Vec3 = .{ .x = 1, .y = 0, .z = 0 };
    try testing.expectApproxEqAbs(2.8, t.hitAlong(.{ .x = -4, .y = 1.7, .z = 0 }, level).?, 1e-5);
    try testing.expectEqual(null, t.hitAlong(.{ .x = -4, .y = 1.7, .z = 1.3 }, level));
    try testing.expectEqual(null, t.hitAlong(.{ .x = -4, .y = 3.7, .z = 0 }, level));
}

test "a bent trunk blocks where it goes, turned with the tree" {
    var t = forTest(0, 0, 0.5);
    t.trunk_height = 4;
    for (&t.trunk, 0..) |*s, k| s.x = @floatFromInt(k); // 0.5 m aside every 0.5 m up
    t.turn = 3;
    const level: Vec3 = .{ .x = 0, .y = 0, .z = 1 };
    try testing.expect(t.hitAlong(.{ .x = 0, .y = 0.2, .z = -4 }, level) != null);
    try testing.expectEqual(null, t.hitAlong(.{ .x = 0, .y = 3.7, .z = -4 }, level));
    try testing.expectApproxEqAbs(3.5, t.hitAlong(.{ .x = -3.5, .y = 3.7, .z = -4 }, level).?, 1e-4);
}
