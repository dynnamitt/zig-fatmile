//! Stones on the ECS: one entity per `core.Stone`, a child (`ChildOf`) of
//! one parent entity per loaded chunk, so a chunk's stones go with it in one
//! delete. No system changes them yet; rendering reads them to build meshes.
const std = @import("std");
const ecs = @import("zflecs");
const core = @import("core");
const flecs = @import("flecs.zig");

/// A stone: the component is `core.Stone` itself.
pub const Stone = core.Stone;

/// On the parent of a chunk's stones: which chunk.
pub const StoneChunk = struct { coord: core.Hex };

pub fn register(world: *ecs.world_t) void {
    ecs.COMPONENT(world, Stone);
    ecs.COMPONENT(world, StoneChunk);
}

/// Spawns chunk `coord`'s stones under a new parent; call between steps.
/// @returns {ecs.entity_t} the parent: pass it to `collect` and `despawnChunk`.
pub fn spawnChunk(world: *ecs.world_t, coord: core.Hex, stones: []const Stone) ecs.entity_t {
    const parent = ecs.new_id(world);
    flecs.set(world, parent, StoneChunk, .{ .coord = coord });
    for (stones) |s| {
        const e = ecs.new_w_pair(world, ecs.ChildOf, parent);
        flecs.set(world, e, Stone, s);
    }
    return parent;
}

/// Deletes a chunk's parent and, with it, every stone under it.
pub fn despawnChunk(world: *ecs.world_t, parent: ecs.entity_t) void {
    ecs.delete(world, parent);
}

/// Appends the stones under `parent` to `out`.
pub fn collect(world: *ecs.world_t, parent: ecs.entity_t, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Stone)) error{OutOfMemory}!void {
    var it = ecs.children(world, parent);
    while (ecs.children_next(&it)) {
        for (it.entities()) |e| {
            const s = ecs.get(world, e, Stone) orelse continue;
            try out.append(gpa, s.*);
        }
    }
}

const testing = std.testing;

fn testStone(i: usize) Stone {
    const x: f32 = @floatFromInt(i);
    return .{ .cell = .zero, .tri = @intCast(i), .center = .{ .x = x, .y = 0, .z = 0 }, .up = core.Vec3.up, .outline = @splat(core.Vec3.zero), .reach = 0.2, .height = 0.1, .inset = 0.6, .shade = 1 };
}

test "a chunk's stones spawn under one parent and go with it" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    const stones = [_]Stone{ testStone(0), testStone(1), testStone(2) };
    const a = spawnChunk(world, .{ .q = 1, .r = 0 }, &stones);
    const b = spawnChunk(world, .{ .q = 0, .r = 1 }, stones[0..1]);
    try testing.expectEqual(1, ecs.get(world, a, StoneChunk).?.coord.q);

    var got: std.ArrayListUnmanaged(Stone) = .empty;
    defer got.deinit(testing.allocator);
    try collect(world, a, testing.allocator, &got);
    try testing.expectEqual(3, got.items.len);
    var tris: u32 = 0;
    for (got.items) |s| tris |= @as(u32, 1) << @intCast(s.tri);
    try testing.expectEqual(0b111, tris);

    despawnChunk(world, a);
    try testing.expect(!ecs.is_alive(world, a));
    var it = ecs.each(world, Stone);
    var left: usize = 0;
    while (ecs.each_next(&it)) left += it.count();
    try testing.expectEqual(1, left);
    got.clearRetainingCapacity();
    try collect(world, b, testing.allocator, &got);
    try testing.expectEqual(1, got.items.len);
}
