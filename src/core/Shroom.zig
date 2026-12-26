//! One shroom in the world: its shape (`shroom.Form`) and where it stands, on
//! a part of the terrain (a hex top, gap quad or junction, `Part`). Always
//! upright: its axis is world up, whatever the part's slope, and its base
//! sinks into a sloped part far enough that no gap shows downhill.
//! `shrooms` places them; `shroom_mesh` builds their meshes.
const std = @import("std");
const shroom = @import("shroom");
const Blocker = @import("Blockers.zig").Blocker;
const Hex = @import("Hex.zig");
const Vec3 = @import("geom").Vec3;
const Shroom = @This();

form: shroom.Form,
/// The cell owning the part it stands on.
cell: Hex,
/// That part's index in the cell (`Part.of`).
part: u8,
/// The base's centre, on the part.
center: Vec3,
/// How far the base ring sinks below `center`, so no gap shows on the
/// downhill side of a sloped part.
sink: f32,

/// World height of the cap's underside.
pub fn undersideY(s: Shroom) f32 {
    return s.center.y + s.form.underside;
}

/// World height of the cap's top.
pub fn topY(s: Shroom) f32 {
    return s.center.y + s.form.top;
}

/// Whether it stands in the way: youth and older, which the walker goes
/// round and a dig can't touch. Infants are walked over, like stones.
pub fn isObstacle(s: Shroom) bool {
    return s.form.age != .infant;
}

/// The widest of its stem and cap: what it covers seen from above.
pub fn reach(s: Shroom) f32 {
    return s.form.reach();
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
pub fn forTest(age: shroom.Species.Age, x: f32, z: f32, stem: f32, cap: f32, underside: f32, top: f32) Shroom {
    return .{ .form = .forTest(age, stem, cap, underside, top), .cell = .zero, .part = 0, .center = .{ .x = x, .y = 0, .z = z }, .sink = 0 };
}

const testing = std.testing;

const level: Vec3 = .{ .x = 1, .y = 0, .z = 0 };
const down: Vec3 = .{ .x = 0, .y = -1, .z = 0 };

test "a shroom, an infant too: the nearer of its stem and cap" {
    const s = Shroom.forTest(.infant, 2, 0, 0.05, 0.1, 0.1, 0.2);
    try testing.expectApproxEqAbs(1.95, s.hitAlong(.{ .x = 0, .y = 0.05, .z = 0 }, level).?, 1e-5);
    try testing.expectApproxEqAbs(2 - 0.1 * @cos(std.math.pi / 6.0), s.hitAlong(.{ .x = 0, .y = 0.15, .z = 0 }, level).?, 1e-5);
    try testing.expectApproxEqAbs(0.8, s.hitAlong(.{ .x = 2, .y = 1, .z = 0 }, down).?, 1e-5);
    try testing.expectEqual(null, s.hitAlong(.{ .x = 0, .y = 0.3, .z = 0 }, level));
}
