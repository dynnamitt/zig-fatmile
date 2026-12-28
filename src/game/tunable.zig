//! Values to change while the game runs, from the Explorer: a component with
//! defaults for all its fields, held by its own entity, so there is one.
//! It may limit fields in a declaration `ranges`: `[2]f32` (least, most) by
//! field name. `get` keeps to them, whatever was set.
const std = @import("std");
const ecs = @import("zflecs");
const flecs = @import("flecs.zig");

/// Registers `T` and sets its defaults.
pub fn register(world: *ecs.world_t, comptime T: type) void {
    flecs.component(world, T);
    flecs.set(world, ecs.id(T), T, .{});
}

/// `T` as it is now, within its ranges; the defaults if someone deleted it.
/// Safe in systems, which only read it.
pub fn get(world: *const ecs.world_t, comptime T: type) T {
    if (!ecs.is_alive(world, ecs.id(T))) return .{}; // flecs asserts on a deleted entity
    var t = (ecs.get(world, ecs.id(T), T) orelse return .{}).*;
    if (@hasDecl(T, "ranges")) inline for (@typeInfo(@TypeOf(T.ranges)).@"struct".field_names) |name| {
        const range: [2]f32 = @field(T.ranges, name);
        @field(t, name) = std.math.clamp(@field(t, name), range[0], range[1]);
    };
    return t;
}

const testing = std.testing;

const Knobs = struct {
    speed: f32 = 1,
    free: f32 = 2,
    on: bool = false,

    pub const ranges = .{ .speed = [2]f32{ 0, 5 } };
};

test "kept in range where there is one; deleted, it's the defaults" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world, Knobs);
    try testing.expectEqual(Knobs{}, get(world, Knobs));
    flecs.set(world, ecs.id(Knobs), Knobs, .{ .speed = 9, .free = 9, .on = true });
    try testing.expectEqual(Knobs{ .speed = 5, .free = 9, .on = true }, get(world, Knobs));
    ecs.remove(world, ecs.id(Knobs), Knobs);
    try testing.expectEqual(Knobs{}, get(world, Knobs));
    flecs.set(world, ecs.id(Knobs), Knobs, .{ .speed = 3 });
    ecs.delete(world, ecs.id(Knobs));
    try testing.expectEqual(Knobs{}, get(world, Knobs));
}
