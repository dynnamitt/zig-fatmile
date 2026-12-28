//! Which prop the player looks at: the tag `InFocus`, on at most one entity.
const std = @import("std");
const ecs = @import("zflecs");
const core = @import("core");
const chunk = @import("chunk.zig");

/// The aim ray meets this prop first, within the player's reach.
pub const InFocus = struct {};

pub fn register(world: *ecs.world_t) void {
    ecs.TAG(world, InFocus);
}

/// Puts `entity` in focus, and whatever else was out of it; null leaves
/// nothing in focus. Call between steps.
pub fn set(world: *ecs.world_t, entity: ?ecs.entity_t) void {
    const id = ecs.id(InFocus);
    if (entity) |e| if (ecs.has_id(world, e, id)) return;
    ecs.remove_all(world, id);
    if (entity) |e| ecs.add_id(world, e, id);
}

/// The entity in focus, if any.
pub fn get(world: *ecs.world_t) ?ecs.entity_t {
    var it = ecs.each(world, InFocus);
    var found: ?ecs.entity_t = null;
    while (ecs.each_next(&it)) {
        if (it.count() > 0) found = it.entities()[0];
    }
    return found;
}

const testing = std.testing;

test "one entity at a time is in focus, and none once it's deleted or let go" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    chunk.register(world);
    const parent = chunk.spawn(world, .zero);
    chunk.spawnAll(world, parent, core.Stone, &.{ core.Stone.forTest(core.Vec3.zero, 0.3, 0.2), core.Stone.forTest(core.Vec3.up, 0.3, 0.2) });
    const down: core.Vec3 = .{ .x = 0, .y = -1, .z = 0 };
    const a = chunk.nearestAlong(world, parent, core.Stone, .{ .x = 0, .y = 3, .z = 0 }, down, 9).?.entity;
    const b = chunk.nearestAlong(world, parent, core.Stone, .{ .x = 0, .y = 0.5, .z = 0 }, down, 9).?.entity;
    try testing.expect(a != b);

    try testing.expectEqual(null, get(world));
    set(world, a);
    set(world, a);
    try testing.expectEqual(a, get(world));
    set(world, b);
    try testing.expectEqual(b, get(world));
    try testing.expect(!ecs.has_id(world, a, ecs.id(InFocus)));
    // Focus doesn't hide a prop from its chunk.
    var stones: std.ArrayListUnmanaged(core.Stone) = .empty;
    defer stones.deinit(testing.allocator);
    try chunk.collect(world, parent, core.Stone, testing.allocator, &stones);
    try testing.expectEqual(2, stones.items.len);
    set(world, null);
    try testing.expectEqual(null, get(world));
    set(world, b);
    ecs.delete(world, b);
    try testing.expectEqual(null, get(world));
}
