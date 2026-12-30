//! The stones the player has picked up, which stay gone when their chunk loads
//! again. Placement gives the same stones each time, so a stone is known by
//! its part and where it lies; no two stones of a part share a centre.
const std = @import("std");
const Hex = @import("Hex.zig");
const Stone = @import("Stone.zig");
const Picked = @This();

const Key = struct {
    cell: Hex,
    part: u8,
    /// The centre's x and z, bit for bit.
    at: [2]u32,

    fn of(s: Stone) Key {
        return .{ .cell = s.cell, .part = s.part, .at = .{ @bitCast(s.center.x), @bitCast(s.center.z) } };
    }
};

keys: std.AutoHashMapUnmanaged(Key, void),

pub const empty: Picked = .{ .keys = .empty };

pub fn deinit(p: *Picked, gpa: std.mem.Allocator) void {
    p.keys.deinit(gpa);
}

/// Forgets them all.
pub fn clear(p: *Picked) void {
    p.keys.clearRetainingCapacity();
}

pub fn add(p: *Picked, gpa: std.mem.Allocator, stone: Stone) error{OutOfMemory}!void {
    try p.keys.put(gpa, .of(stone), {});
}

pub fn has(p: *const Picked, stone: Stone) bool {
    return p.keys.contains(.of(stone));
}

/// Removes the picked ones from `list`, keeping the order of the rest.
pub fn drop(p: *const Picked, list: *std.ArrayListUnmanaged(Stone)) void {
    if (p.keys.count() == 0) return;
    var kept: usize = 0;
    for (list.items) |s| {
        if (p.has(s)) continue;
        list.items[kept] = s;
        kept += 1;
    }
    list.shrinkRetainingCapacity(kept);
}

const testing = std.testing;
const Chunk = @import("Chunk.zig");
const props = @import("props.zig");
const test_data = @import("test_data.zig");

test "a picked stone is gone when its chunk is placed again, and nothing else changes" {
    const gpa = testing.allocator;
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var picked: Picked = .empty;
    defer picked.deinit(gpa);
    var before: props.Placed = .{};
    defer before.deinit(gpa);
    try props.forChunk(.{}, &.neutral, chunk, test_data.NoEdits{}, &picked, .none, gpa, &before);
    const gone = before.stones.items.len / 2;
    try picked.add(gpa, before.stones.items[gone]);

    var after: props.Placed = .{};
    defer after.deinit(gpa);
    try props.forChunk(.{}, &.neutral, chunk, test_data.NoEdits{}, &picked, .none, gpa, &after);
    _ = before.stones.orderedRemove(gone);
    try testing.expectEqualSlices(Stone, before.stones.items, after.stones.items);
    try testing.expectEqual(before.shrooms.items.len, after.shrooms.items.len);
    try testing.expectEqual(before.plants.items.len, after.plants.items.len);

    picked.clear();
    try props.forChunk(.{}, &.neutral, chunk, test_data.NoEdits{}, &picked, .none, gpa, &after);
    try testing.expectEqual(before.stones.items.len + 1, after.stones.items.len);
}
