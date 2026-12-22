//! Picking a prop with a ray: how far along it a stone or shroom is first
//! met. `game.focus` puts the nearest one within reach in focus.
const std = @import("std");
const Stone = @import("Stone.zig");
const Shroom = @import("Shroom.zig");
const Blocker = @import("Blockers.zig").Blocker;
const Vec3 = @import("vec.zig").Vec3;

/// How far along a ray `prop` is first met.
/// @param prop {Stone|Shroom} a stone (its near mesh's faces and its base)
///   or a shroom of any age (its stem's and cap's cylinders, the ones that
///   stop the walker for youth and older).
/// @param origin {Vec3} where the ray starts.
/// @param dir {Vec3} its direction, unit length.
/// @returns {?f32} the distance, 0 if `origin` is inside, or null if the
///   ray misses it.
pub fn along(prop: anytype, origin: Vec3, dir: Vec3) ?f32 {
    return switch (@TypeOf(prop)) {
        Stone => alongStone(prop, origin, dir),
        Shroom => {
            const stem, const cap = Blocker.ofShroom(prop);
            const a = stem.hitAlong(origin, dir) orelse return cap.hitAlong(origin, dir);
            return @min(a, cap.hitAlong(origin, dir) orelse a);
        },
        else => @compileError("not a prop"),
    };
}

/// A stone is convex: the ray is inside it where it is behind the planes of
/// all 14 faces at once.
fn alongStone(s: Stone, origin: Vec3, dir: Vec3) ?f32 {
    // A ray passing wide of the ball round it needs no faces.
    const to = s.center.sub(origin);
    const ball = s.reach + s.height;
    const miss = to.sub(dir.scale(to.dot(dir)));
    if (miss.dot(miss) > ball * ball) return null;

    var span: Span = .{};
    span.clip(s.center, s.up.scale(-1), origin, dir);
    span.clip(s.center.add(s.up.scale(s.height)), s.up, origin, dir);
    const rings = [_][6]Vec3{ s.ring(.base), s.ring(.wall), s.ring(.top) };
    for (rings[0..2], rings[1..3]) |lo, hi| for (0..6) |i| {
        const normal = lo[(i + 1) % 6].sub(lo[i]).cross(hi[i].sub(lo[i]));
        span.clip(lo[i], normal, origin, dir);
    };
    return if (span.from <= span.to) span.from else null;
}

/// The stretch of a ray, from its origin on, behind every plane so far.
const Span = struct {
    from: f32 = 0,
    to: f32 = std.math.inf(f32),

    /// Keeps the stretch behind the plane through `at` facing `normal`.
    fn clip(s: *Span, at: Vec3, normal: Vec3, origin: Vec3, dir: Vec3) void {
        const above = origin.sub(at).dot(normal);
        const rate = dir.dot(normal);
        if (rate < 0) {
            s.from = @max(s.from, -above / rate);
        } else if (rate > 0) {
            s.to = @min(s.to, -above / rate);
        } else if (above > 0) s.to = -1; // alongside it, outside
    }
};

const testing = std.testing;

const level: Vec3 = .{ .x = 1, .y = 0, .z = 0 };
const down: Vec3 = .{ .x = 0, .y = -1, .z = 0 };

test "a stone: its top, its wall, its bevel, inside, and misses" {
    const s = Stone.forTest(.{ .x = 3, .y = 1, .z = 0 }, 0.5, 0.4);
    try testing.expectApproxEqAbs(2 - 0.4, along(s, .{ .x = 3, .y = 3, .z = 0 }, down).?, 1e-5);
    // Level at a corner of the wall, between the base's reach and its inset.
    const wall = along(s, .{ .x = 0, .y = 1.1, .z = 0 }, level).?;
    try testing.expect(wall > 2.5 and wall < 2.5 + 0.5 * (1 - Stone.wall_inset));
    // Down beside the top but over the bevel: lower than the top.
    const bevel = along(s, .{ .x = 3.4, .y = 3, .z = 0 }, down).?;
    try testing.expect(bevel > 1.6 and bevel < 2);
    try testing.expectEqual(0, along(s, s.center.add(Vec3.up.scale(0.1)), level).?);
    try testing.expectEqual(null, along(s, .{ .x = 0, .y = 1.5, .z = 0 }, level)); // over it
    try testing.expectEqual(null, along(s, .{ .x = 3.49, .y = 1.39, .z = -2 }, .{ .x = 0, .y = 0, .z = 1 })); // off the bevel, within the ball
    try testing.expectEqual(null, along(s, .{ .x = 5, .y = 1.1, .z = 0 }, level)); // behind
}

test "a shroom, an infant too: the nearer of its stem and cap" {
    const s = Shroom.forTest(.infant, 2, 0, 0.05, 0.1, 0.1, 0.2);
    try testing.expectApproxEqAbs(1.95, along(s, .{ .x = 0, .y = 0.05, .z = 0 }, level).?, 1e-5);
    try testing.expectApproxEqAbs(2 - 0.1 * @cos(std.math.pi / 6.0), along(s, .{ .x = 0, .y = 0.15, .z = 0 }, level).?, 1e-5);
    try testing.expectApproxEqAbs(0.8, along(s, .{ .x = 2, .y = 1, .z = 0 }, down).?, 1e-5);
    try testing.expectEqual(null, along(s, .{ .x = 0, .y = 0.3, .z = 0 }, level));
}
