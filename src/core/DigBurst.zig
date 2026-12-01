//! The burst a dig throws out of a cell: chips of the cell's old top that
//! fly up and out on ballistic arcs and shrink away. Each chip starts
//! inside a solid hex torus that the dug cell holds: its centre line follows
//! the old face's rim, pulled in by the tube radius, so the torus fits within
//! the rim and its top is the old face height. All of them burst at once,
//! when the cell drops.
//!
//! Every chip's state is a closed formula of time: a burst stores only its
//! seed, so `chips(t)` regenerates them from it, in the same order.
const std = @import("std");
const Vec3 = @import("vec.zig").Vec3;
const ChunkMesh = @import("ChunkMesh.zig");
const DigBurst = @This();

/// Chips per burst: 8 per rim side, 6 deep.
pub const n_chips = 6 * 48;
/// The torus's tube radius, m.
pub const tube_radius: f32 = 0.2;
/// Seconds from the dig until every chip has shrunk away.
pub const lifetime: f32 = 1.1;
/// m/s².
pub const gravity: f32 = 9.81;
/// A chip's size at the dig, m: centre to corner of its hexagon, scaled per
/// chip by 0.6 to 1.
pub const chip_size: f32 = 0.14;
/// Launch speeds, m/s: up, outward from the cell's centre, away from the
/// tube's centre line (which blows the torus apart), and a random part on
/// every axis.
pub const up_speed: f32 = 4;
pub const out_speed: f32 = 2.5;
pub const tube_speed: f32 = 1.5;
pub const jitter_speed: f32 = 1;

/// The old face's rim corners, in order round the cell; all at the old height.
rim: [6]Vec3,
/// The old face's colour, lit as the terrain lights a flat face.
color: u32,
seed: u64,

/// The burst of a cell whose face rim was `rim` before the dig.
/// @param rim {[6]Vec3} the old face's corners, in order; their y is the old height.
/// @param seed {u64} picks the chips' spread; the same seed, the same burst.
pub fn init(rim: [6]Vec3, seed: u64) DigBurst {
    const style: ChunkMesh.Style = .{};
    return .{ .rim = rim, .color = style.flatColor(rim[0].y), .seed = seed };
}

/// Old face centre (the rim's mean).
pub fn centre(b: DigBurst) Vec3 {
    var c: Vec3 = .zero;
    for (b.rim) |v| c = c.add(v);
    return c.scale(1.0 / 6.0);
}

pub const Chip = struct {
    at: Vec3,
    /// Centre to corner, m; 0 once it has shrunk away.
    size: f32,
};

/// The chips at `t` seconds after the dig, in a fixed order.
pub fn chips(b: DigBurst, t: f32) Iterator {
    return .{ .burst = b, .t = t, .prng = .init(b.seed), .c = b.centre() };
}

pub const Iterator = struct {
    burst: DigBurst,
    t: f32,
    prng: std.Random.DefaultPrng,
    c: Vec3,
    i: usize = 0,

    pub fn next(it: *Iterator) ?Chip {
        if (it.i == n_chips) return null;
        defer it.i += 1;
        const start = it.launch();
        const t = it.t;
        const at = start.at.add(start.vel.scale(t)).add(Vec3.up.scale(-0.5 * gravity * t * t));
        const left = @max(0, 1 - t / lifetime);
        return .{ .at = at, .size = start.size * left };
    }

    const Launch = struct { at: Vec3, vel: Vec3, size: f32 };

    /// Chip `i`'s start inside the torus and its launch velocity.
    fn launch(it: *Iterator) Launch {
        const r = it.prng.random();
        const rim = it.burst.rim;
        const side = it.i % 6; // even spread over the sides
        const p = rim[side].lerp(rim[(side + 1) % 6], r.float(f32));
        var out = p.sub(it.c);
        out.y = 0;
        out = out.normalize();
        // The tube's centre line: in from the rim and down from the top by its radius.
        const line = p.sub(out.scale(tube_radius)).add(Vec3.up.scale(-tube_radius));
        // A point of the tube's disc in the (out, up) plane, even over its area.
        const rho = tube_radius * @sqrt(r.float(f32));
        const phi = std.math.tau * r.float(f32);
        const across = out.scale(@cos(phi)).add(Vec3.up.scale(@sin(phi)));
        const jitter: Vec3 = .{ .x = r.float(f32) * 2 - 1, .y = r.float(f32) * 2 - 1, .z = r.float(f32) * 2 - 1 };
        const vel = Vec3.up.scale(up_speed).add(out.scale(out_speed)).add(across.scale(tube_speed)).add(jitter.scale(jitter_speed));
        return .{ .at = line.add(across.scale(rho)), .vel = vel, .size = chip_size * (0.6 + 0.4 * r.float(f32)) };
    }
};

const testing = std.testing;

/// A regular flat-top rim of corner radius `radius` round `c`.
fn testRim(c: Vec3, radius: f32) [6]Vec3 {
    var rim: [6]Vec3 = undefined;
    for (&rim, 0..) |*v, k| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(k));
        v.* = c.add(.{ .x = radius * @cos(a), .y = 0, .z = radius * @sin(a) });
    }
    return rim;
}

const test_centre: Vec3 = .{ .x = 10, .y = 7, .z = -4 };
const test_radius: f32 = 3.5;

test "at the dig every chip is inside the torus: top at the old height, within the rim" {
    const b: DigBurst = .init(testRim(test_centre, test_radius), 1);
    var it = b.chips(0);
    var n: usize = 0;
    var top: f32 = -std.math.inf(f32);
    while (it.next()) |chip| : (n += 1) {
        try testing.expect(chip.at.y <= test_centre.y + 1e-5);
        try testing.expect(chip.at.y >= test_centre.y - 2 * tube_radius - 1e-5);
        top = @max(top, chip.at.y);
        const d = Vec3.length(.{ .x = chip.at.x - test_centre.x, .y = 0, .z = chip.at.z - test_centre.z });
        try testing.expect(d <= test_radius + 1e-4);
        // In the tube: near the rim, not the cell's middle (a flat-top hex's
        // sides are at least √3/2 of the corner radius out).
        try testing.expect(d >= test_radius * @sqrt(3.0) / 2.0 - 2 * tube_radius - 1e-4);
        try testing.expect(chip.size > 0);
    }
    try testing.expectEqual(n_chips, n);
    try testing.expect(top > test_centre.y - tube_radius); // the top half is used
}

test "chips fly up and out, then are gone at the lifetime" {
    const b: DigBurst = .init(testRim(test_centre, test_radius), 2);
    const Stats = struct { mean_y: f32, mean_d: f32, max_size: f32 };
    const stats = struct {
        fn of(burst: DigBurst, t: f32) Stats {
            var it = burst.chips(t);
            var s: Stats = .{ .mean_y = 0, .mean_d = 0, .max_size = 0 };
            while (it.next()) |chip| {
                s.mean_y += chip.at.y / n_chips;
                s.mean_d += Vec3.length(.{ .x = chip.at.x - test_centre.x, .y = 0, .z = chip.at.z - test_centre.z }) / n_chips;
                s.max_size = @max(s.max_size, chip.size);
            }
            return s;
        }
    }.of;
    var last = stats(b, 0);
    for (1..12) |k| {
        const s = stats(b, @as(f32, @floatFromInt(k)) * lifetime / 11);
        try testing.expect(s.mean_d > last.mean_d); // always outward
        try testing.expect(s.max_size < last.max_size); // always shrinking
        last = s;
    }
    try testing.expect(stats(b, 0.2).mean_y > stats(b, 0).mean_y + 0.3); // it goes up first
    try testing.expectEqual(0, stats(b, lifetime).max_size);
    try testing.expectEqual(0, stats(b, 2 * lifetime).max_size);
}

test "the same seed gives the same burst, another seed another" {
    const rim = testRim(test_centre, test_radius);
    var a = DigBurst.init(rim, 7).chips(0.3);
    var same = DigBurst.init(rim, 7).chips(0.3);
    var other = DigBurst.init(rim, 8).chips(0.3);
    var differ = false;
    while (a.next()) |x| {
        try testing.expectEqual(x, same.next().?);
        differ = differ or !std.meta.eql(x, other.next().?);
    }
    try testing.expect(differ);
}

test "the colour is the old face's" {
    const style: ChunkMesh.Style = .{};
    const low: DigBurst = .init(testRim(.{ .x = 0, .y = 2, .z = 0 }, 3), 1);
    const high: DigBurst = .init(testRim(.{ .x = 0, .y = 18, .z = 0 }, 3), 1);
    try testing.expectEqual(style.flatColor(2), low.color);
    try testing.expectEqual(style.flatColor(18), high.color);
    try testing.expect(low.color != high.color);
}
