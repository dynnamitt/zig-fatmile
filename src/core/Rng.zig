//! A seeded random stream for what the game places itself (`stones`,
//! `shrooms`): SplitMix64, keyed by a seed, a cell and a stream number
//! alone, so a placement depends on nothing else and a chunk built again
//! gets the same draws.
const std = @import("std");
const Hex = @import("Hex.zig");
const Rng = @This();

inner: std.Random.SplitMix64,

/// @param stream {u8} which of the cell's streams: a part's index
///   (`Part.of`), or any other number for another.
pub fn init(seed: u32, cell: Hex, stream: u8) Rng {
    const key = [_]i32{ cell.q, cell.r, stream };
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
