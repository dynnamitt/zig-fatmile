//! Irregular hexagons in a plane: a stone's base and a shroom's stem. Corners are
//! `(u, v)` pairs, counter-clockwise; a caller maps them onto its plane.
const std = @import("std");
const Rng = @import("Rng.zig");
const Vec3 = @import("vec.zig").Vec3;

/// How a hexagon strays from a regular one.
pub const Jitter = struct {
    /// How far each corner's angle strays, in radians.
    angle: f32,
    /// How far each corner's distance strays, as a fraction of the reach.
    reach: f32,
    /// Smallest difference between two side lengths, as a fraction of the reach.
    min_side: f32,
    /// Tries before giving up.
    attempts: u32,
};

/// A stretch along one axis before the outline is scaled to its reach.
pub const Stretch = struct {
    factor: f32 = 1,
    /// A unit vector in the plane.
    axis: [2]f32 = .{ 1, 0 },
};

/// A random hexagon of reach 1: convex, counter-clockwise, six different
/// side lengths, its farthest corner exactly 1 out, its first corner near
/// angle `turn`. Null if `jitter.attempts` tries found none.
pub fn jittered(rng: *Rng, jitter: Jitter, turn: f32, stretch: Stretch) ?[6][2]f32 {
    for (0..jitter.attempts) |_| {
        var o: [6][2]f32 = undefined;
        var far: f32 = 0;
        for (&o, 0..) |*p, i| {
            const angle = turn + std.math.pi / 3.0 * @as(f32, @floatFromInt(i)) + rng.range(.{ -jitter.angle, jitter.angle });
            const r = rng.range(.{ 1 - jitter.reach, 1 + jitter.reach });
            const x = @cos(angle) * r;
            const y = @sin(angle) * r;
            const along = (stretch.factor - 1) * (x * stretch.axis[0] + y * stretch.axis[1]);
            p.* = .{ x + along * stretch.axis[0], y + along * stretch.axis[1] };
            far = @max(far, p[0] * p[0] + p[1] * p[1]);
        }
        // Both checks hold at any scale: scale only an outline that passes.
        far = @sqrt(far);
        if (!isConvex(o) or !sidesDiffer(o, jitter.min_side * far)) continue;
        for (&o) |*p| p.* = .{ p[0] / far, p[1] / far };
        return o;
    }
    return null;
}

/// A regular hexagon's corners `reach` from the origin, level, counter-clockwise
/// round world up, the first at angle `turn` from +x towards −z.
pub fn regular(reach: f32, turn: f32) [6]Vec3 {
    var out: [6]Vec3 = undefined;
    for (&out, 0..) |*c, i| {
        const a = turn + std.math.pi / 3.0 * @as(f32, @floatFromInt(i));
        c.* = .{ .x = reach * @cos(a), .y = 0, .z = -reach * @sin(a) };
    }
    return out;
}

/// `corners`, offsets from an axis, scaled by `k` round the axis at `center`
/// and moved by `lift`.
pub fn ring(center: Vec3, corners: [6]Vec3, k: f32, lift: Vec3) [6]Vec3 {
    var out: [6]Vec3 = undefined;
    for (&out, corners) |*o, p| o.* = center.add(p.scale(k)).add(lift);
    return out;
}

/// The area of an outline.
pub fn area(o: [6][2]f32) f32 {
    var sum: f32 = 0;
    for (0..6) |i| {
        const a = o[i];
        const b = o[(i + 1) % 6];
        sum += a[0] * b[1] - b[0] * a[1];
    }
    return sum / 2;
}

/// Whether each corner turns counter-clockwise (left), so the outline is convex.
pub fn isConvex(o: [6][2]f32) bool {
    for (0..6) |i| {
        const a = o[i];
        const b = o[(i + 1) % 6];
        const c = o[(i + 2) % 6];
        if ((b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0]) <= 0) return false;
    }
    return true;
}

/// Whether no two sides are within `min` of the same length.
pub fn sidesDiffer(o: [6][2]f32, min: f32) bool {
    var sides: [6]f32 = undefined;
    for (&sides, 0..) |*l, i| {
        const a = o[i];
        const b = o[(i + 1) % 6];
        l.* = @sqrt((b[0] - a[0]) * (b[0] - a[0]) + (b[1] - a[1]) * (b[1] - a[1]));
    }
    for (0..6) |i| for (i + 1..6) |j| {
        if (@abs(sides[i] - sides[j]) < min) return false;
    };
    return true;
}
