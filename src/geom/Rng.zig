//! A seeded random stream: SplitMix64, keyed by a seed, a place (a cell's two
//! coordinates) and a stream number alone, so what is drawn from it depends on
//! nothing else, and the same key gives the same draws.
const std = @import("std");
const Rng = @This();

inner: std.Random.SplitMix64,

/// @param at {[2]i32} the place, such as a cell (`core.Hex.key`).
/// @param stream {u8} which of the place's streams.
pub fn init(seed: u32, at: [2]i32, stream: u8) Rng {
    const key = [_]i32{ at[0], at[1], stream };
    return .{ .inner = .init(std.hash.Wyhash.hash(seed, std.mem.asBytes(&key))) };
}

/// Uniform in `0..1`, 1 excluded.
pub fn unit(r: *Rng) f32 {
    return @as(f32, @floatFromInt(r.inner.next() >> 40)) / (1 << 24);
}

/// Uniform in `0..n`, `n` excluded.
pub fn index(r: *Rng, n: usize) usize {
    return @intCast(r.inner.next() % n);
}

pub fn range(r: *Rng, lo_hi: [2]f32) f32 {
    return lo_hi[0] + (lo_hi[1] - lo_hi[0]) * r.unit();
}

/// The index in `weights` that a draw `u` (`unit`) falls on, each as likely as
/// its share of their sum.
/// @returns {?usize} null if all are 0, or if `u` rounds up to the end.
pub fn weighted(weights: []const f32, u: f32) ?usize {
    var sum: f32 = 0;
    for (weights) |w| sum += w;
    var running: f32 = 0;
    for (weights, 0..) |w, i| {
        running += w;
        if (u * sum < running) return i;
    }
    return null;
}

test "weighted: by shares, never one of weight 0, none if all are" {
    const w = [_]f32{ 0, 1, 0, 3 };
    try std.testing.expectEqual(1, weighted(&w, 0));
    try std.testing.expectEqual(1, weighted(&w, 0.24));
    try std.testing.expectEqual(3, weighted(&w, 0.25));
    try std.testing.expectEqual(3, weighted(&w, 0.99));
    try std.testing.expectEqual(null, weighted(&.{ 0, 0 }, 0.5));
}
