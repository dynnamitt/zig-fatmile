//! Stones on the ECS: one entity per `core.Stone`, a child (`ChildOf`) of
//! one parent entity per loaded chunk, so a chunk's stones go with it in one
//! delete, and a dig deletes only the ones it clears (`despawnWhere`). No
//! system changes them yet; rendering reads them to build meshes.
const std = @import("std");
const ecs = @import("zflecs");
const core = @import("core");
const flecs = @import("flecs.zig");

/// A stone: the component is `core.Stone` itself.
pub const Stone = core.Stone;

pub fn register(world: *ecs.world_t) void {
    ecs.COMPONENT(world, Stone);
}

/// Spawns a chunk's stones under a new parent; call between steps.
/// @returns {ecs.entity_t} the parent: pass it to `collect`, `despawnWhere`
///   and `despawnChunk`.
pub fn spawnChunk(world: *ecs.world_t, stones: []const Stone) ecs.entity_t {
    const parent = ecs.new_id(world);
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

/// Deletes the stones under `parent` that `which.despawns(Stone)` picks;
/// call between steps.
pub fn despawnWhere(world: *ecs.world_t, parent: ecs.entity_t, gpa: std.mem.Allocator, which: anytype) error{OutOfMemory}!void {
    // Collected first: deleting while iterating would move the rows under it.
    var doomed: std.ArrayListUnmanaged(ecs.entity_t) = .empty;
    defer doomed.deinit(gpa);
    const q = under(world, parent);
    defer ecs.query_fini(q);
    var it = ecs.query_iter(world, q);
    while (ecs.query_next(&it)) {
        for (it.entities(), ecs.field(&it, Stone, 0).?) |e, s| {
            if (which.despawns(s)) doomed.append(gpa, e) catch |err| {
                ecs.iter_fini(&it);
                return err;
            };
        }
    }
    for (doomed.items) |e| ecs.delete(world, e);
}

/// Appends the stones under `parent` to `out`.
pub fn collect(world: *ecs.world_t, parent: ecs.entity_t, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Stone)) error{OutOfMemory}!void {
    const q = under(world, parent);
    defer ecs.query_fini(q);
    var it = ecs.query_iter(world, q);
    while (ecs.query_next(&it)) {
        out.appendSlice(gpa, ecs.field(&it, Stone, 0).?) catch |err| {
            ecs.iter_fini(&it);
            return err;
        };
    }
}

/// A query of the stones under `parent`, table by table, so each table's
/// `Stone` column is read whole (`ecs.field(&it, Stone, 0)`); free it with
/// `ecs.query_fini`.
fn under(world: *ecs.world_t, parent: ecs.entity_t) *ecs.query_t {
    var desc: ecs.query_desc_t = .{};
    desc.terms[0] = .{ .id = ecs.id(Stone), .inout = .In };
    desc.terms[1] = .{ .id = ecs.pair(ecs.ChildOf, parent) };
    // Fails only for a malformed query, and these terms are fixed.
    return ecs.query_init(world, &desc) catch unreachable;
}

const testing = std.testing;

fn testStone(i: usize) Stone {
    const x: f32 = @floatFromInt(i);
    return .{ .cell = .zero, .part = @intCast(i), .center = .{ .x = x, .y = 0, .z = 0 }, .up = core.Vec3.up, .outline = @splat(core.Vec3.zero), .reach = 0.2, .margin = 0, .height = 0.1, .inset = 0.6, .shade = 1 };
}

test "a chunk's stones spawn under one parent and go with it" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    const stones = [_]Stone{ testStone(0), testStone(1), testStone(2) };
    const a = spawnChunk(world, &stones);
    const b = spawnChunk(world, stones[0..1]);

    var got: std.ArrayListUnmanaged(Stone) = .empty;
    defer got.deinit(testing.allocator);
    try collect(world, a, testing.allocator, &got);
    try testing.expectEqual(3, got.items.len);
    var parts: u32 = 0;
    for (got.items) |s| parts |= @as(u32, 1) << @intCast(s.part);
    try testing.expectEqual(0b111, parts);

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

test "despawnWhere deletes only the stones it picks" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    const stones = [_]Stone{ testStone(0), testStone(1), testStone(2), testStone(3) };
    const parent = spawnChunk(world, &stones);
    // A child that isn't a stone is left alone.
    const other = ecs.new_w_pair(world, ecs.ChildOf, parent);
    const Odd = struct {
        pub fn despawns(_: @This(), s: Stone) bool {
            return s.part % 2 == 1;
        }
    };
    try despawnWhere(world, parent, testing.allocator, Odd{});
    var got: std.ArrayListUnmanaged(Stone) = .empty;
    defer got.deinit(testing.allocator);
    try collect(world, parent, testing.allocator, &got);
    try testing.expectEqual(2, got.items.len);
    for (got.items) |s| try testing.expect(s.part % 2 == 0);
    try testing.expect(ecs.is_alive(world, other));
}
