//! One stone: an irregular hexagon lying on a part of the terrain (a hex
//! top, gap quad or junction, `stones.Part`), every side a
//! different length. From its base it rises as a short, near-vertical wall,
//! then an inset bevel ring slopes in to its flat top, which sets its height.
//! `stones` places them; `stone_mesh` builds their triangles.
const std = @import("std");
const Hex = @import("Hex.zig");
const Vec3 = @import("vec.zig").Vec3;
const Stone = @This();

/// The wall's top, as a fraction of `height`.
pub const wall_height: f32 = 0.55;
/// The wall's top outline, as a fraction of the base's: it leans in a little.
pub const wall_inset: f32 = 0.96;

/// The cell owning the part the stone lies on.
cell: Hex,
/// That part's index in the cell (`stones.Part.of`).
part: u8,
/// The base's centre, on the part.
center: Vec3,
/// The part's unit normal, pointing up: the stone's axis.
up: Vec3,
/// The base's six corners as offsets from `center`, in the part's plane,
/// counter-clockwise round `up`. Convex, with six different side lengths.
outline: [6]Vec3,
/// Distance from `center` to the base's farthest corner.
reach: f32,
/// Clear ground the stone keeps round it, in metres: another stone of its
/// part keeps both reaches plus the larger of their margins away.
margin: f32,
/// The top's height above the base, along `up`.
height: f32,
/// The top outline, as a fraction of the base's.
inset: f32,
/// Light on this stone, as a fraction (`0..1`): stones differ a little.
shade: f32,

/// The rings a stone's mesh joins, bottom to top.
pub const Ring = enum { base, wall, top };

/// The corners of ring `r`, in world space, counter-clockwise round `up`.
pub fn ring(s: Stone, r: Ring) [6]Vec3 {
    const scale: f32, const rise: f32 = switch (r) {
        .base => .{ 1, 0 },
        .wall => .{ wall_inset, wall_height * s.height },
        .top => .{ s.inset, s.height },
    };
    const lift = s.up.scale(rise);
    var out: [6]Vec3 = undefined;
    for (&out, s.outline) |*p, o| p.* = s.center.add(o.scale(scale)).add(lift);
    return out;
}

/// How far along a ray the stone (its near mesh's faces and its base) is first met.
/// @param origin {Vec3} where the ray starts.
/// @param dir {Vec3} its direction, unit length.
/// @returns {?f32} the distance, 0 if `origin` is inside, or null if the
///   ray misses it.
pub fn hitAlong(s: Stone, origin: Vec3, dir: Vec3) ?f32 {
    // A ray passing wide of the ball round it needs no faces.
    const to = s.center.sub(origin);
    const ball = s.reach + s.height;
    const miss = to.sub(dir.scale(to.dot(dir)));
    if (miss.dot(miss) > ball * ball) return null;

    // A stone is convex: the ray is inside it where it is behind the planes
    // of all 14 faces at once.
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

/// A stone on level ground at `center`, its base a regular hexagon with a
/// corner towards +x: for tests elsewhere that need one of a given shape.
pub fn forTest(center: Vec3, reach: f32, height: f32) Stone {
    var outline: [6]Vec3 = undefined;
    for (&outline, 0..) |*o, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i));
        o.* = .{ .x = reach * @cos(a), .y = 0, .z = -reach * @sin(a) };
    }
    return .{ .cell = .zero, .part = 0, .center = center, .up = Vec3.up, .outline = outline, .reach = reach, .margin = 0, .height = height, .inset = 0.6, .shade = 1 };
}

const testing = std.testing;

test "rings rise along up and shrink towards the top" {
    const s = Stone.forTest(.{ .x = 1, .y = 2, .z = 3 }, 1, 0.5);
    const base = s.ring(.base);
    const wall = s.ring(.wall);
    const top = s.ring(.top);
    try testing.expectEqual(2, base[0].y);
    try testing.expectApproxEqAbs(2 + wall_height * 0.5, wall[3].y, 1e-6);
    try testing.expectApproxEqAbs(2.5, top[5].y, 1e-6);
    try testing.expectApproxEqAbs(0.6, top[0].sub(s.center.add(Vec3.up.scale(0.5))).length(), 1e-6);
}

const level: Vec3 = .{ .x = 1, .y = 0, .z = 0 };
const down: Vec3 = .{ .x = 0, .y = -1, .z = 0 };

test "a stone: its top, its wall, its bevel, inside, and misses" {
    const s = Stone.forTest(.{ .x = 3, .y = 1, .z = 0 }, 0.5, 0.4);
    try testing.expectApproxEqAbs(2 - 0.4, s.hitAlong(.{ .x = 3, .y = 3, .z = 0 }, down).?, 1e-5);
    // Level at a corner of the wall, between the base's reach and its inset.
    const wall = s.hitAlong(.{ .x = 0, .y = 1.1, .z = 0 }, level).?;
    try testing.expect(wall > 2.5 and wall < 2.5 + 0.5 * (1 - Stone.wall_inset));
    // Down beside the top but over the bevel: lower than the top.
    const bevel = s.hitAlong(.{ .x = 3.4, .y = 3, .z = 0 }, down).?;
    try testing.expect(bevel > 1.6 and bevel < 2);
    try testing.expectEqual(0, s.hitAlong(s.center.add(Vec3.up.scale(0.1)), level).?);
    try testing.expectEqual(null, s.hitAlong(.{ .x = 0, .y = 1.5, .z = 0 }, level)); // over it
    try testing.expectEqual(null, s.hitAlong(.{ .x = 3.49, .y = 1.39, .z = -2 }, .{ .x = 0, .y = 0, .z = 1 })); // off the bevel, within the ball
    try testing.expectEqual(null, s.hitAlong(.{ .x = 5, .y = 1.1, .z = 0 }, level)); // behind
}
