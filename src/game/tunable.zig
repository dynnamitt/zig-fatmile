//! Values to change while the game runs, from the Explorer: a component with
//! defaults for all its fields, held by its own entity, so there is one.
//! It may limit fields in a declaration `ranges`: `[2]f32` (least, most) by
//! field name, which goes for every number in an array or a struct. `get` keeps to
//! them, whatever was set, and `within` does for components held elsewhere
//! (`params.zig`).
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
    return within(T, (ecs.get(world, ecs.id(T), T) orelse return .{}).*);
}

/// `value` with every field that has one in its range (`T.ranges`).
pub fn within(comptime T: type, value: T) T {
    var t = value;
    if (@hasDecl(T, "ranges")) inline for (@typeInfo(@TypeOf(T.ranges)).@"struct".field_names) |name| {
        limit(&@field(t, name), @field(T.ranges, name));
    };
    return t;
}

/// Keeps `v`, a number, or every number in an array or struct, to `range`.
fn limit(v: anytype, range: [2]f32) void {
    switch (@typeInfo(@TypeOf(v.*))) {
        .float => v.* = std.math.clamp(v.*, range[0], range[1]),
        .int => v.* = std.math.clamp(v.*, @as(@TypeOf(v.*), @intFromFloat(range[0])), @as(@TypeOf(v.*), @intFromFloat(range[1]))),
        .array => for (v) |*x| limit(x, range),
        .@"struct" => |s| inline for (s.field_names) |name| limit(&@field(v, name), range),
        else => @compileError("a " ++ @typeName(@TypeOf(v.*)) ++ " has no range"),
    }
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

test "a range goes for whole numbers, and all of an array or struct" {
    const Many = struct {
        n: u32,
        pair: [2]f32,
        parts: struct { a: f32, b: f32 },
        pub const ranges = .{ .n = [2]f32{ 1, 9 }, .pair = [2]f32{ 0, 1 }, .parts = [2]f32{ -1, 1 } };
    };
    try testing.expectEqual(Many{ .n = 1, .pair = .{ 0, 1 }, .parts = .{ .a = -1, .b = 0.5 } }, within(Many, .{ .n = 0, .pair = .{ -3, 3 }, .parts = .{ .a = -2, .b = 0.5 } }));
    try testing.expectEqual(9, within(Many, .{ .n = 4_000_000_000, .pair = .{ 0, 1 }, .parts = .{ .a = 0, .b = 0 } }).n);
}
