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
    var outline: [6]Vec3 = undefined;
    for (&outline, 0..) |*o, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i));
        o.* = .{ .x = @cos(a), .y = 0, .z = -@sin(a) };
    }
    const s: Stone = .{ .cell = .{ .q = 0, .r = 0 }, .part = 0, .center = .{ .x = 1, .y = 2, .z = 3 }, .up = Vec3.up, .outline = outline, .reach = 1, .margin = 0, .height = 0.5, .inset = 0.6, .shade = 1 };
    const base = s.ring(.base);
    const wall = s.ring(.wall);
    const top = s.ring(.top);
    try testing.expectEqual(2, base[0].y);
    try testing.expectApproxEqAbs(2 + wall_height * 0.5, wall[3].y, 1e-6);
    try testing.expectApproxEqAbs(2.5, top[5].y, 1e-6);
    try testing.expectApproxEqAbs(0.6, top[0].sub(s.center.add(Vec3.up.scale(0.5))).length(), 1e-6);
}
