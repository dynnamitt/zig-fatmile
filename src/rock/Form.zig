//! One rock's shape: an irregular hexagon in a plane, every side a different
//! length. From its base it rises as a short, near-vertical wall, then an
//! inset bevel ring slopes in to its flat top, which sets its height. `mesh`
//! builds its triangles; where it lies is the game's to say.
//!
//! It is made in two steps, as the caller may want the base's area:
//! `drawBase`, then `init`.
const std = @import("std");
const geom = @import("geom");
const Mineral = @import("Mineral.zig");
const Rng = geom.Rng;
const Vec3 = geom.Vec3;
const Form = @This();

/// The wall's top, as a fraction of `height`.
pub const wall_height: f32 = 0.55;
/// The wall's top outline, as a fraction of the base's: it leans in a little.
pub const wall_inset: f32 = 0.96;

/// The plane's unit normal: the rock's axis.
up: Vec3,
/// The base's six corners as offsets from its centre, in the plane,
/// counter-clockwise round `up`. Convex, with six different side lengths.
outline: [6]Vec3,
/// Distance from the centre to the base's farthest corner.
reach: f32,
/// The top's height above the base, along `up`.
height: f32,
/// The top outline, as a fraction of the base's.
inset: f32,
/// Light on this rock, as a fraction (`0..1`): rocks differ a little.
shade: f32,

/// How a base strays from a regular hexagon.
const jitter: geom.outline.Jitter = .{ .angle = 0.18, .reach = 0.2, .min_side = 0.02, .attempts = 12 };

/// The plane a rock lies in: two unit axes at right angles, and its normal.
pub const Plane = struct { e1: Vec3, e2: Vec3, up: Vec3 };

/// A random base of reach 1, in its plane's (e1, e2) axes, stretched along a
/// random axis (`outline.jittered`). Null if no try gave one.
pub fn drawBase(mineral: *const Mineral, rng: *Rng) ?[6][2]f32 {
    const stretch = rng.range(.{ 1, mineral.max_stretch });
    const axis = rng.range(.{ 0, std.math.tau });
    const turn = rng.range(.{ 0, std.math.tau });
    return geom.outline.jittered(rng, jitter, turn, .{ .factor = stretch, .axis = .{ @cos(axis), @sin(axis) } });
}

/// A rock on `base` (`drawBase`) scaled to `reach`, lying in `plane`.
pub fn init(mineral: *const Mineral, base: [6][2]f32, reach: f32, plane: Plane, rng: *Rng) Form {
    var out: [6]Vec3 = undefined;
    for (&out, base) |*o, p| o.* = plane.e1.scale(p[0] * reach).add(plane.e2.scale(p[1] * reach));
    return .{
        .up = plane.up,
        .outline = out,
        .reach = reach,
        .height = reach * rng.range(mineral.height),
        .inset = rng.range(mineral.inset),
        .shade = rng.range(mineral.shade),
    };
}

/// The rings a rock's mesh joins, bottom to top.
pub const Ring = enum { base, wall, top };

/// The corners of ring `r` of the rock at `center`, counter-clockwise round `up`.
pub fn ring(s: Form, center: Vec3, r: Ring) [6]Vec3 {
    const scale: f32, const rise: f32 = switch (r) {
        .base => .{ 1, 0 },
        .wall => .{ wall_inset, wall_height * s.height },
        .top => .{ s.inset, s.height },
    };
    const lift = s.up.scale(rise);
    var out: [6]Vec3 = undefined;
    for (&out, s.outline) |*p, o| p.* = center.add(o.scale(scale)).add(lift);
    return out;
}

/// How far along a ray the rock at `center` (its near mesh's faces and its base) is first met.
/// @param origin {Vec3} where the ray starts.
/// @param dir {Vec3} its direction, unit length.
/// @returns {?f32} the distance, 0 if `origin` is inside, or null if the
///   ray misses it.
pub fn hitAlong(s: Form, center: Vec3, origin: Vec3, dir: Vec3) ?f32 {
    // A ray passing wide of the ball round it needs no faces.
    const to = center.sub(origin);
    const ball = s.reach + s.height;
    const miss = to.sub(dir.scale(to.dot(dir)));
    if (miss.dot(miss) > ball * ball) return null;

    // A rock is convex: the ray is inside it where it is behind the planes
    // of all 14 faces at once.
    var span: Span = .{};
    span.clip(center, s.up.scale(-1), origin, dir);
    span.clip(center.add(s.up.scale(s.height)), s.up, origin, dir);
    const rings = [_][6]Vec3{ s.ring(center, .base), s.ring(center, .wall), s.ring(center, .top) };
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

/// A rock lying level, its base a regular hexagon with a corner towards +x:
/// for tests, here and elsewhere, that need one of a given shape.
pub fn forTest(reach: f32, height: f32) Form {
    var outline: [6]Vec3 = undefined;
    for (&outline, 0..) |*o, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i));
        o.* = .{ .x = reach * @cos(a), .y = 0, .z = -reach * @sin(a) };
    }
    return .{ .up = Vec3.up, .outline = outline, .reach = reach, .height = height, .inset = 0.6, .shade = 1 };
}

const testing = std.testing;
const minerals = @import("minerals.zig");

test "bases: convex hexagons, counter-clockwise, six different sides, reach 1" {
    var made: usize = 0;
    for (0..500) |i| {
        var rng: Rng = .init(7, .{ @intCast(i), 0 }, 0);
        const o = drawBase(minerals.of(.basalt), &rng) orelse continue;
        made += 1;
        try testing.expect(geom.outline.isConvex(o) and geom.outline.sidesDiffer(o, jitter.min_side));
        var far: f32 = 0;
        for (o) |p| far = @max(far, @sqrt(p[0] * p[0] + p[1] * p[1]));
        try testing.expectApproxEqAbs(1, far, 1e-5);
    }
    try testing.expect(made > 480);
}

test "rings rise along up and shrink towards the top" {
    const s = Form.forTest(1, 0.5);
    const at: Vec3 = .{ .x = 1, .y = 2, .z = 3 };
    const base = s.ring(at, .base);
    const wall = s.ring(at, .wall);
    const top = s.ring(at, .top);
    try testing.expectEqual(2, base[0].y);
    try testing.expectApproxEqAbs(2 + wall_height * 0.5, wall[3].y, 1e-6);
    try testing.expectApproxEqAbs(2.5, top[5].y, 1e-6);
    try testing.expectApproxEqAbs(0.6, top[0].sub(at.add(Vec3.up.scale(0.5))).length(), 1e-6);
}

const level: Vec3 = .{ .x = 1, .y = 0, .z = 0 };
const down: Vec3 = .{ .x = 0, .y = -1, .z = 0 };

test "a rock: its top, its wall, its bevel, inside, and misses" {
    const s = Form.forTest(0.5, 0.4);
    const at: Vec3 = .{ .x = 3, .y = 1, .z = 0 };
    try testing.expectApproxEqAbs(2 - 0.4, s.hitAlong(at, .{ .x = 3, .y = 3, .z = 0 }, down).?, 1e-5);
    // Level at a corner of the wall, between the base's reach and its inset.
    const wall = s.hitAlong(at, .{ .x = 0, .y = 1.1, .z = 0 }, level).?;
    try testing.expect(wall > 2.5 and wall < 2.5 + 0.5 * (1 - wall_inset));
    // Down beside the top but over the bevel: lower than the top.
    const bevel = s.hitAlong(at, .{ .x = 3.4, .y = 3, .z = 0 }, down).?;
    try testing.expect(bevel > 1.6 and bevel < 2);
    try testing.expectEqual(0, s.hitAlong(at, at.add(Vec3.up.scale(0.1)), level).?);
    try testing.expectEqual(null, s.hitAlong(at, .{ .x = 0, .y = 1.5, .z = 0 }, level)); // over it
    try testing.expectEqual(null, s.hitAlong(at, .{ .x = 3.49, .y = 1.39, .z = -2 }, .{ .x = 0, .y = 0, .z = 1 })); // off the bevel, within the ball
    try testing.expectEqual(null, s.hitAlong(at, .{ .x = 5, .y = 1.1, .z = 0 }, level)); // behind
}
