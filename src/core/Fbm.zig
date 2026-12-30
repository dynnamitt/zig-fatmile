//! Seeded 2D gradient noise (Perlin's, with gradients hashed from the
//! lattice point instead of a permutation table), summed over octaves.
//! zig-fatmile's own noise, for what the game places on the terrain itself
//! (`stones`); the terrain's height and radius noise stay apicult's.
//! The same inputs give the same value on every platform.
const std = @import("std");
const Fbm = @This();

/// Each octave takes its own, counting up from this one: keep the seeds of two
/// noises further apart than their octaves.
seed: u32,
/// Octaves summed, each at twice the frequency and half the amplitude.
octaves: u32 = 3,
/// World units per noise unit: about the size of a feature.
scale: f32,

/// The noise at world point `x`, `z`.
/// @returns {f32} in `-1..1`, centred on 0.
pub fn sample(f: Fbm, x: f32, z: f32) f32 {
    var sum: f32 = 0;
    var amp: f32 = 1;
    var total: f32 = 0;
    var freq: f32 = 1 / f.scale;
    for (0..f.octaves) |i| {
        sum += amp * gradient(f.seed +% @as(u32, @intCast(i)), x * freq, z * freq);
        total += amp;
        amp *= 0.5;
        freq *= 2;
    }
    return std.math.clamp(sum / total, -1, 1);
}

/// The noise at `x`, `z` mapped to `0..1` by two `levels` of it, each on
/// a `0..1` scale: 0 below the first, rising to 1 at the second. Where
/// scenery grows, and how much (`stones`, `shrooms`).
pub fn level(f: Fbm, levels: [2]f32, x: f32, z: f32) f32 {
    return rise(levels, f.sample(x, z));
}

/// `level` for a `sample` taken already.
pub fn rise(levels: [2]f32, sampled: f32) f32 {
    const v = (sampled + 1) / 2;
    return std.math.clamp((v - levels[0]) / (levels[1] - levels[0]), 0, 1);
}

/// One octave: Perlin's gradient noise at `x`, `z` in noise units, scaled
/// to about `-1..1` (unit gradients top out at √½).
fn gradient(seed: u32, x: f32, z: f32) f32 {
    const x0 = @floor(x);
    const z0 = @floor(z);
    const fx = x - x0;
    const fz = z - z0;
    const ix: i32 = @intFromFloat(x0);
    const iz: i32 = @intFromFloat(z0);
    const n00 = dotGrad(hash(seed, ix, iz), fx, fz);
    const n10 = dotGrad(hash(seed, ix +% 1, iz), fx - 1, fz);
    const n01 = dotGrad(hash(seed, ix, iz +% 1), fx, fz - 1);
    const n11 = dotGrad(hash(seed, ix +% 1, iz +% 1), fx - 1, fz - 1);
    const u = fade(fx);
    const v = fade(fz);
    const a = std.math.lerp(n00, n10, u);
    const b = std.math.lerp(n01, n11, u);
    return std.math.sqrt2 * std.math.lerp(a, b, v);
}

/// Perlin's quintic easing: flat at 0 and 1, so octaves join smoothly.
fn fade(t: f32) f32 {
    return t * t * t * (t * (t * 6 - 15) + 10);
}

/// One of 8 unit gradients, picked by `h`, dotted with the offset `dx`, `dz`.
fn dotGrad(h: u32, dx: f32, dz: f32) f32 {
    const d = std.math.sqrt1_2;
    const g: [2]f32 = switch (h & 7) {
        0 => .{ 1, 0 },
        1 => .{ -1, 0 },
        2 => .{ 0, 1 },
        3 => .{ 0, -1 },
        4 => .{ d, d },
        5 => .{ -d, d },
        6 => .{ d, -d },
        else => .{ -d, -d },
    };
    return g[0] * dx + g[1] * dz;
}

/// A well-mixed hash of a lattice point.
fn hash(seed: u32, x: i32, z: i32) u32 {
    var h = seed *% 0x9E3779B1 ^ @as(u32, @bitCast(x)) *% 0x85EBCA77 ^ @as(u32, @bitCast(z)) *% 0xC2B2AE3D;
    h ^= h >> 15;
    h *%= 0x2C1B3C6D;
    h ^= h >> 12;
    h *%= 0x297A2D39;
    h ^= h >> 15;
    return h;
}

const testing = std.testing;

test "the same seed and point give the same value; another seed doesn't" {
    const a: Fbm = .{ .seed = 7, .scale = 10 };
    const b: Fbm = .{ .seed = 8, .scale = 10 };
    try testing.expectEqual(a.sample(3.3, -12.1), a.sample(3.3, -12.1));
    try testing.expect(a.sample(3.3, -12.1) != b.sample(3.3, -12.1));
}

test "values stay in -1..1, average near 0 and use the range" {
    const f: Fbm = .{ .seed = 271, .scale = 16 };
    var sum: f32 = 0;
    var lo: f32 = 1;
    var hi: f32 = -1;
    const n = 200;
    for (0..n) |i| for (0..n) |j| {
        const v = f.sample(@as(f32, @floatFromInt(i)) * 1.7 - 150, @as(f32, @floatFromInt(j)) * 1.3 - 120);
        try testing.expect(v >= -1 and v <= 1);
        sum += v;
        lo = @min(lo, v);
        hi = @max(hi, v);
    };
    try testing.expectApproxEqAbs(0, sum / (n * n), 0.1);
    try testing.expect(lo < -0.4 and hi > 0.4);
}

test "it is smooth: a small step changes it a little" {
    const f: Fbm = .{ .seed = 3, .scale = 16 };
    var x: f32 = -40;
    while (x < 40) : (x += 0.37) {
        try testing.expect(@abs(f.sample(x, 5) - f.sample(x + 0.01, 5)) < 0.01);
    }
}

test "it is zero on the lattice of the coarsest octave, one octave only" {
    const f: Fbm = .{ .seed = 11, .octaves = 1, .scale = 4 };
    try testing.expectApproxEqAbs(0, f.sample(8, -12), 1e-6);
}
