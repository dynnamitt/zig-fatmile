//! A loaded chunk's props on the ECS: one parent entity per chunk, and one
//! entity per prop (`core.Tree`, `core.Stone`, `core.Shroom`, any component) as its
//! child (`ChildOf`), so a chunk's props go with it in one delete, and a dig
//! deletes only the ones it clears (`despawnWhere`). No system changes them
//! yet; rendering reads them to build meshes.
const std = @import("std");
const ecs = @import("zflecs");
const core = @import("core");
const flecs = @import("flecs.zig");

pub fn register(world: *ecs.world_t) void {
    flecs.component(world, core.Tree);
    flecs.component(world, core.Stone);
    flecs.component(world, core.Shroom);
}

/// A new, empty parent for the props of chunk `coord`, named after it
/// (`chunk_3_-2`). A chunk has one at a time.
pub fn spawn(world: *ecs.world_t, coord: core.Hex) ecs.entity_t {
    var buf: [32]u8 = undefined; // two i32s fit
    const name = std.fmt.bufPrintSentinel(&buf, "chunk_{d}_{d}", .{ coord.q, coord.r }, 0) catch unreachable;
    return ecs.set_name(world, ecs.new_id(world), name);
}

/// Spawns one entity of component `T` for each of `items` under `parent`;
/// call between steps.
pub fn spawnAll(world: *ecs.world_t, parent: ecs.entity_t, comptime T: type, items: []const T) void {
    for (items) |x| {
        const e = ecs.new_w_pair(world, ecs.ChildOf, parent);
        flecs.set(world, e, T, x);
    }
}

/// Deletes a chunk's parent and, with it, every prop under it.
pub fn despawn(world: *ecs.world_t, parent: ecs.entity_t) void {
    ecs.delete(world, parent);
}

/// Deletes the `T`s under `parent` that `which.picks(T)` picks; call
/// between steps.
pub fn despawnWhere(world: *ecs.world_t, parent: ecs.entity_t, comptime T: type, gpa: std.mem.Allocator, which: anytype) error{OutOfMemory}!void {
    // Collected first: deleting while iterating would move the rows under it.
    var doomed: std.ArrayListUnmanaged(ecs.entity_t) = .empty;
    defer doomed.deinit(gpa);
    const q = under(world, parent, T);
    defer ecs.query_fini(q);
    var it = ecs.query_iter(world, q);
    while (ecs.query_next(&it)) {
        for (it.entities(), ecs.field(&it, T, 0).?) |e, x| {
            if (which.picks(x)) doomed.append(gpa, e) catch |err| {
                ecs.iter_fini(&it);
                return err;
            };
        }
    }
    for (doomed.items) |e| ecs.delete(world, e);
}

/// Appends the `T`s under `parent` to `out`.
pub fn collect(world: *ecs.world_t, parent: ecs.entity_t, comptime T: type, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(T)) error{OutOfMemory}!void {
    const q = under(world, parent, T);
    defer ecs.query_fini(q);
    var it = ecs.query_iter(world, q);
    while (ecs.query_next(&it)) {
        out.appendSlice(gpa, ecs.field(&it, T, 0).?) catch |err| {
            ecs.iter_fini(&it);
            return err;
        };
    }
}

/// A prop a ray meets, and how far along it, in metres.
pub const Hit = struct { entity: ecs.entity_t, distance: f32 };

/// The `T` under `parent` that a ray meets first (`T.hitAlong`).
/// @param origin {core.Vec3} where the ray starts.
/// @param dir {core.Vec3} its direction, unit length.
/// @param max_dist {f32} how far to look, m.
/// @returns {?Hit} the prop, or null if it meets none within `max_dist`.
pub fn nearestAlong(world: *ecs.world_t, parent: ecs.entity_t, comptime T: type, origin: core.Vec3, dir: core.Vec3, max_dist: f32) ?Hit {
    var first: ?Hit = null;
    const q = under(world, parent, T);
    defer ecs.query_fini(q);
    var it = ecs.query_iter(world, q);
    while (ecs.query_next(&it)) {
        for (it.entities(), ecs.field(&it, T, 0).?) |e, x| {
            const d = x.hitAlong(origin, dir) orelse continue;
            if (d <= max_dist and (first == null or d < first.?.distance)) first = .{ .entity = e, .distance = d };
        }
    }
    return first;
}

/// A query of the `T`s under `parent`, table by table, so each table's `T`
/// column is read whole (`ecs.field(&it, T, 0)`); free it with
/// `ecs.query_fini`.
fn under(world: *ecs.world_t, parent: ecs.entity_t, comptime T: type) *ecs.query_t {
    var desc: ecs.query_desc_t = .{};
    desc.terms[0] = .{ .id = ecs.id(T), .inout = .In };
    desc.terms[1] = .{ .id = ecs.pair(ecs.ChildOf, parent) };
    // Fails only for a malformed query, and these terms are fixed.
    return ecs.query_init(world, &desc) catch unreachable;
}

const testing = std.testing;

const Stone = core.Stone;

fn testStone(i: usize) Stone {
    var s: Stone = .forTest(.{ .x = @floatFromInt(i), .y = 0, .z = 0 }, 0.2, 0.1);
    s.part = @intCast(i);
    return s;
}

fn testShroom(i: usize) core.Shroom {
    var s: core.Shroom = .forTest(.youth, @floatFromInt(i), 0, 0.1, 0.2, 0.3, 0.5);
    s.part = @intCast(i);
    return s;
}

fn spawnChunk(world: *ecs.world_t, coord: core.Hex, stones: []const Stone) ecs.entity_t {
    const parent = spawn(world, coord);
    spawnAll(world, parent, Stone, stones);
    return parent;
}

test "a chunk's props spawn under one parent and go with it" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    const stones = [_]Stone{ testStone(0), testStone(1), testStone(2) };
    const a = spawnChunk(world, .zero, &stones);
    const shrooms = [_]core.Shroom{ testShroom(0), testShroom(1) };
    spawnAll(world, a, core.Shroom, &shrooms);
    const b = spawnChunk(world, .{ .q = 3, .r = -2 }, stones[0..1]);
    try testing.expectEqual(b, ecs.lookup(world, "chunk_3_-2"));

    var got: std.ArrayListUnmanaged(Stone) = .empty;
    defer got.deinit(testing.allocator);
    try collect(world, a, Stone, testing.allocator, &got);
    try testing.expectEqual(3, got.items.len);
    var parts: u32 = 0;
    for (got.items) |s| parts |= @as(u32, 1) << @intCast(s.part);
    try testing.expectEqual(0b111, parts);

    var mushrooms: std.ArrayListUnmanaged(core.Shroom) = .empty;
    defer mushrooms.deinit(testing.allocator);
    try collect(world, a, core.Shroom, testing.allocator, &mushrooms);
    try testing.expectEqual(2, mushrooms.items.len);

    despawn(world, a);
    try testing.expect(!ecs.is_alive(world, a));
    try testing.expectEqual(0, ecs.lookup(world, "chunk_0_0")); // free for when it loads again
    var it = ecs.each(world, Stone);
    var left: usize = 0;
    while (ecs.each_next(&it)) left += it.count();
    try testing.expectEqual(1, left);
    var its = ecs.each(world, core.Shroom);
    while (ecs.each_next(&its)) try testing.expectEqual(0, its.count());
    got.clearRetainingCapacity();
    try collect(world, b, Stone, testing.allocator, &got);
    try testing.expectEqual(1, got.items.len);
}

test "despawnWhere deletes only the props of its type it picks" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    const stones = [_]Stone{ testStone(0), testStone(1), testStone(2), testStone(3) };
    const parent = spawnChunk(world, .zero, &stones);
    spawnAll(world, parent, core.Shroom, &.{ testShroom(1), testShroom(3) });
    // A child that isn't a stone is left alone.
    const other = ecs.new_w_pair(world, ecs.ChildOf, parent);
    const Odd = struct {
        pub fn picks(_: @This(), s: Stone) bool {
            return s.part % 2 == 1;
        }
    };
    try despawnWhere(world, parent, Stone, testing.allocator, Odd{});
    var got: std.ArrayListUnmanaged(Stone) = .empty;
    defer got.deinit(testing.allocator);
    try collect(world, parent, Stone, testing.allocator, &got);
    try testing.expectEqual(2, got.items.len);
    var mushrooms: std.ArrayListUnmanaged(core.Shroom) = .empty;
    defer mushrooms.deinit(testing.allocator);
    try collect(world, parent, core.Shroom, testing.allocator, &mushrooms);
    try testing.expectEqual(2, mushrooms.items.len);
    for (got.items) |s| try testing.expect(s.part % 2 == 0);
    try testing.expect(ecs.is_alive(world, other));
}

test "nearestAlong: the first prop of its type the ray meets, within reach" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    const parent = spawnChunk(world, .zero, &.{ Stone.forTest(.{ .x = 5, .y = 0, .z = 0 }, 0.5, 0.4), Stone.forTest(.{ .x = 3, .y = 0, .z = 0 }, 0.5, 0.4) });
    spawnAll(world, parent, core.Shroom, &.{core.Shroom.forTest(.infant, 1, 0, 0.1, 0.2, 0.3, 0.4)});
    const from: core.Vec3 = .{ .x = 0, .y = 0.1, .z = 0 };
    const dir: core.Vec3 = .{ .x = 1, .y = 0, .z = 0 };
    const stone = nearestAlong(world, parent, Stone, from, dir, 7).?;
    try testing.expectEqual(3, ecs.get(world, stone.entity, Stone).?.center.x);
    try testing.expectApproxEqAbs(0.9, nearestAlong(world, parent, core.Shroom, from, dir, 7).?.distance, 1e-5);
    try testing.expectEqual(null, nearestAlong(world, parent, Stone, from, dir, 2));
    try testing.expectEqual(null, nearestAlong(world, parent, Stone, from, dir.scale(-1), 7));
}
