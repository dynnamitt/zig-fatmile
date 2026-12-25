//! The view behind the title: from high over the spawn point of a world of
//! its own (`world.title_seed`), turning slowly round.
const std = @import("std");
const Vec3 = @import("vec.zig").Vec3;
const motion = @import("motion.zig");

/// How high the eye is over the ground, m.
pub const eye_height: f32 = 9;
/// How far down it looks, rad.
const pitch: f32 = -0.12;
/// How fast it turns, rad/s: once round in two and a half minutes.
const turn_rate: f32 = std.math.tau / 150.0;

/// The direction of view, unit length.
/// @param yaw {f32} from `turn`.
pub fn dir(yaw: f32) Vec3 {
    return motion.lookDir(yaw, pitch);
}

/// The yaw `dt` seconds after it was `yaw`, rad.
pub fn turn(yaw: f32, dt: f32) f32 {
    return @mod(yaw + turn_rate * dt, std.math.tau);
}

test "the view comes round" {
    try std.testing.expectApproxEqAbs(std.math.pi, turn(0, 75), 1e-4);
    try std.testing.expectApproxEqAbs(0.1, turn(0.1, 150), 1e-4);
    try std.testing.expect(dir(1).y < 0);
}
