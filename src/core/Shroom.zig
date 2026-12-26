//! One shroom: a stem and a cap, both hexagonal, standing on a part of the
//! terrain (a hex top, gap quad or junction, `Part`). Always upright: its
//! axis is world up, whatever the part's slope, and its base sinks into a
//! sloped part far enough that no gap shows downhill. The cap is a regular
//! hexagon; the stem's corners stray a little (more with age, `Species`).
//! `shrooms` places them; `shroom_mesh` builds their triangles.
const std = @import("std");
const Blocker = @import("Blockers.zig").Blocker;
const Hex = @import("Hex.zig");
const Species = @import("Species.zig");
const Vec3 = @import("geom").Vec3;
const Shroom = @This();

species: Species.Kind,
age: Species.Age,
/// The cell owning the part it stands on.
cell: Hex,
/// That part's index in the cell (`Part.of`).
part: u8,
/// The base's centre, on the part.
center: Vec3,
/// The stem's widest outline as offsets from `center`, level (`y` 0),
/// counter-clockwise round world up. Convex, six different side lengths.
stem: [6]Vec3,
/// Distance from the stem's axis to its farthest corner.
stem_reach: f32,
/// Distance from the axis to each corner of the cap's regular hexagon.
cap_reach: f32,
/// Angle of the cap's first corner round world up, from +x towards −z
/// (counter-clockwise from above).
cap_turn: f32,
/// The cap's underside above `center`.
underside: f32,
/// The cap's top above `center`.
top: f32,
/// How far the base ring sinks below `center`, so no gap shows on the
/// downhill side of a sloped part.
sink: f32,
/// Light on this shroom, as a fraction: shrooms differ a little.
shade: f32,
/// Its cap's colours scaled by this: some darker, some lighter
/// (`Species.capTone`).
tone: f32,

/// The cap's corners as offsets from the axis, level, counter-clockwise
/// round world up.
pub fn capCorners(s: Shroom) [6]Vec3 {
    var out: [6]Vec3 = undefined;
    for (&out, 0..) |*c, i| {
        const a = s.cap_turn + std.math.pi / 3.0 * @as(f32, @floatFromInt(i));
        c.* = .{ .x = s.cap_reach * @cos(a), .y = 0, .z = -s.cap_reach * @sin(a) };
    }
    return out;
}

/// World height of the cap's underside.
pub fn undersideY(s: Shroom) f32 {
    return s.center.y + s.underside;
}

/// World height of the cap's top.
pub fn topY(s: Shroom) f32 {
    return s.center.y + s.top;
}

/// Whether it stands in the way: youth and older, which the walker goes
/// round and a dig can't touch. Infants are walked over, like stones.
pub fn isObstacle(s: Shroom) bool {
    return s.age != .infant;
}

/// The widest of its stem and cap: what it covers seen from above.
pub fn reach(s: Shroom) f32 {
    return @max(s.stem_reach, s.cap_reach);
}

/// How far along a ray the shroom (its stem's and cap's cylinders) is first met.
/// @param origin {Vec3} where the ray starts.
/// @param dir {Vec3} its direction, unit length.
/// @returns {?f32} the distance, 0 if `origin` is inside, or null if the
///   ray misses it.
pub fn hitAlong(s: Shroom, origin: Vec3, dir: Vec3) ?f32 {
    return Blocker.firstAlong(&Blocker.ofShroom(s), origin, dir);
}

/// A shroom on level ground at `x`, `z`, its stem a regular hexagon of
/// reach `stem`: for tests elsewhere that need one shroom of a given shape.
pub fn forTest(age: Species.Age, x: f32, z: f32, stem: f32, cap: f32, underside: f32, top: f32) Shroom {
    var s: Shroom = .{ .species = .steinsopp, .age = age, .cell = .zero, .part = 0, .center = .{ .x = x, .y = 0, .z = z }, .stem = undefined, .stem_reach = stem, .cap_reach = stem, .cap_turn = 0, .underside = underside, .top = top, .sink = 0, .shade = 1, .tone = 1 };
    s.stem = s.capCorners();
    s.cap_reach = cap;
    return s;
}

const testing = std.testing;

test "the cap: a regular hexagon, counter-clockwise from above" {
    const s: Shroom = .{ .species = .steinsopp, .age = .adult, .cell = .zero, .part = 0, .center = .{ .x = 1, .y = 2, .z = 3 }, .stem = @splat(Vec3.zero), .stem_reach = 0.3, .cap_reach = 1.2, .cap_turn = 0.4, .underside = 1.1, .top = 1.5, .sink = 0, .shade = 1, .tone = 1 };
    const c = s.capCorners();
    for (c, 0..) |p, i| {
        const next = c[(i + 1) % 6];
        try testing.expectApproxEqAbs(1.2, p.length(), 1e-5);
        // A regular hexagon's side is its reach.
        try testing.expectApproxEqAbs(1.2, next.sub(p).length(), 1e-5);
        try testing.expect(p.cross(next).dot(Vec3.up) > 0);
    }
    try testing.expectEqual(3.1, s.undersideY());
    try testing.expectEqual(3.5, s.topY());
}

const level: Vec3 = .{ .x = 1, .y = 0, .z = 0 };
const down: Vec3 = .{ .x = 0, .y = -1, .z = 0 };

test "a shroom, an infant too: the nearer of its stem and cap" {
    const s = Shroom.forTest(.infant, 2, 0, 0.05, 0.1, 0.1, 0.2);
    try testing.expectApproxEqAbs(1.95, s.hitAlong(.{ .x = 0, .y = 0.05, .z = 0 }, level).?, 1e-5);
    try testing.expectApproxEqAbs(2 - 0.1 * @cos(std.math.pi / 6.0), s.hitAlong(.{ .x = 0, .y = 0.15, .z = 0 }, level).?, 1e-5);
    try testing.expectApproxEqAbs(0.8, s.hitAlong(.{ .x = 2, .y = 1, .z = 0 }, down).?, 1e-5);
    try testing.expectEqual(null, s.hitAlong(.{ .x = 0, .y = 0.3, .z = 0 }, level));
}
