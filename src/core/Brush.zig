//! The undergrowth the walker wades through: how much slower it goes there.
//! Kept per chunk, like `Blockers`; the stream sets a chunk's once its young
//! plants are grown or a dig clears some, and removes them when it unloads.
//! A plant may lean out over the next chunk, so a point's chunk and the 6 round
//! it hold every one that can reach it.
const std = @import("std");
const Hex = @import("Hex.zig");
const trees = @import("trees.zig");
const world = @import("world.zig");
const Brush = @This();

/// The walker's speed in the thick of a plant, as a share of its speed on open
/// ground. Plants don't add up.
pub const pace: f32 = 0.7;
/// How far from its stem a plant slows all it does, as a share of its reach;
/// from there out to its reach it slows less and less.
const thick: f32 = 0.5;

const Circle = struct { x: f32, z: f32, r: f32 };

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
/// @param grown {[]const trees.Planted} its young plants (`Sprouts.grown`).
pub fn set(b: *Brush, coord: Hex, grown: []const trees.Planted) error{OutOfMemory}!void {
    const list = try b.allocator.alloc(Circle, grown.len);
    errdefer b.allocator.free(list);
    for (list, grown) |*c, p| c.* = .{ .x = p.tree.base.x, .z = p.tree.base.z, .r = p.shape.reach * p.tree.radius };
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
    const home = Hex.fromWorld(x, z, world.hex_size).toLowerRes(world.chunk_radius);
    var slowest: f32 = 1;
    for ([_]Hex{home} ++ home.neighbors()) |coord| for (b.by_chunk.get(coord) orelse continue) |c| {
        const in = (1 - std.math.hypot(x - c.x, z - c.z) / c.r) / (1 - thick);
        slowest = @min(slowest, std.math.lerp(1, pace, std.math.clamp(in, 0, 1)));
    };
    return slowest;
}

/// One plant reaching `r` at `x`, `z`, for tests.
pub fn setForTest(b: *Brush, x: f32, z: f32, r: f32) !void {
    var shape: @import("TreeShape.zig") = undefined;
    shape.reach = 2;
    const coord = Hex.fromWorld(x, z, world.hex_size).toLowerRes(world.chunk_radius);
    try b.set(coord, &.{.{ .tree = .forTest(x, z, r / 2), .shape = shape }});
}

const testing = std.testing;

test "slows the walker in a plant, most by its stem, from the next chunk too" {
    var b: Brush = .init(testing.allocator);
    defer b.deinit();
    try testing.expectEqual(1, b.paceAt(0, 0));
    // Right inside chunk 0,0's edge, so the plant hangs out over the next.
    var x: f32 = 0;
    while (Hex.fromWorld(x + 0.1, 0, world.hex_size).toLowerRes(world.chunk_radius).eql(.zero)) x += 0.1;
    try b.setForTest(x, 0, 2);
    try testing.expectEqual(1, b.paceAt(x + 2.01, 0));
    try testing.expectApproxEqAbs((1 + pace) / 2, b.paceAt(x + 1.5, 0), 1e-3);
    for ([_]f32{ -1, 0, 0.9 }) |d| try testing.expectApproxEqAbs(pace, b.paceAt(x + d, 0), 1e-3);
    b.remove(.zero);
    try testing.expectEqual(1, b.paceAt(x, 0));
}
