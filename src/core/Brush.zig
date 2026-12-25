//! What the walker wades through, the undergrowth and the low branches of
//! trees (`trees.Planted.wade`): how much slower it goes there.
//! Kept per chunk, like `Blockers`; the stream sets a chunk's when its trees are
//! placed, again once its young plants are grown or a dig clears some, and removes
//! them when it unloads.
//! A plant may lean out over the next chunk, so a point's chunk and the 6 round
//! it hold every one that can reach it.
const std = @import("std");
const Hex = @import("Hex.zig");
const streaming = @import("streaming.zig");
const Brush = @This();

/// The walker's speed in the thick of a plant, as a share of its speed on open
/// ground. Plants don't add up.
pub const pace: f32 = 0.7;
/// How far from its stem a plant slows all it does, as a share of its reach;
/// from there out to its reach it slows less and less.
const thick: f32 = 0.5;

/// One plant, or a tree's low branches, seen from above: its stem and its reach.
pub const Circle = struct { x: f32, z: f32, r: f32 };

allocator: std.mem.Allocator,
by_chunk: std.AutoHashMapUnmanaged(Hex, []const Circle) = .empty,

pub fn init(allocator: std.mem.Allocator) Brush {
    return .{ .allocator = allocator };
}

pub fn deinit(b: *Brush) void {
    var it = b.by_chunk.valueIterator();
    while (it.next()) |list| b.allocator.free(list.*);
    b.by_chunk.deinit(b.allocator);
}

/// Sets chunk `coord`'s plants, replacing any.
/// @param plants {[]const Circle} copied; `trees.wadeCircles` gives them.
pub fn set(b: *Brush, coord: Hex, plants: []const Circle) error{OutOfMemory}!void {
    const list = try b.allocator.dupe(Circle, plants);
    errdefer b.allocator.free(list);
    if (try b.by_chunk.fetchPut(b.allocator, coord, list)) |old| b.allocator.free(old.value);
}

/// Drops chunk `coord`'s plants, if it has any.
pub fn remove(b: *Brush, coord: Hex) void {
    const kv = b.by_chunk.fetchRemove(coord) orelse return;
    b.allocator.free(kv.value);
}

/// How fast the walker goes at world point `x`, `z`.
/// @returns {f32} a share of its speed: 1 on open ground, down to `pace`.
pub fn paceAt(b: *const Brush, x: f32, z: f32) f32 {
    var slowest: f32 = 1;
    for (streaming.chunksRound(x, z)) |coord| for (b.by_chunk.get(coord) orelse continue) |c| {
        const in = (1 - std.math.hypot(x - c.x, z - c.z) / c.r) / (1 - thick);
        slowest = @min(slowest, std.math.lerp(1, pace, std.math.clamp(in, 0, 1)));
    };
    return slowest;
}

const testing = std.testing;

test "slows the walker in a plant, most by its stem, from the next chunk too" {
    var b: Brush = .init(testing.allocator);
    defer b.deinit();
    try testing.expectEqual(1, b.paceAt(0, 0));
    // Right inside chunk 0,0's edge, so the plant hangs out over the next.
    var x: f32 = 0;
    while (streaming.chunkAt(x + 0.1, 0).eql(.zero)) x += 0.1;
    try b.set(.zero, &.{.{ .x = x, .z = 0, .r = 2 }});
    try testing.expectEqual(1, b.paceAt(x + 2.01, 0));
    try testing.expectApproxEqAbs((1 + pace) / 2, b.paceAt(x + 1.5, 0), 1e-3);
    for ([_]f32{ -1, 0, 0.9 }) |d| try testing.expectApproxEqAbs(pace, b.paceAt(x + d, 0), 1e-3);
    b.remove(.zero);
    try testing.expectEqual(1, b.paceAt(x, 0));
}
