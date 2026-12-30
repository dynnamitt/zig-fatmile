//! zflecs helpers that work around its bindings. Use these instead of
//! `ecs.COMPONENT`, `ecs.set`, `ecs.set_pair`, `ecs.set_id` and `ecs.ADD_SYSTEM*`.
const ecs = @import("zflecs");
const config = @import("config");
const reflect = @import("reflect.zig");

// zflecs declares ecs_set_id as returning entity_t, but flecs 4.1 returns void.
// Native ABIs ignore the bogus return value; on wasm, wasm-ld replaces the call
// with a trap. So declare it correctly and avoid ecs.set.
extern fn ecs_set_id(world: *ecs.world_t, entity: ecs.entity_t, component: ecs.id_t, size: usize, ptr: ?*const anyopaque) void;

/// Registers component `T`, a struct. In `-Dexplorer` builds flecs also learns
/// its fields (`reflect.describe`), so the Explorer can show them, and what it is,
/// if it has a line `brief`.
pub fn component(world: *ecs.world_t, comptime T: type) void {
    ecs.COMPONENT(world, T);
    if (config.explorer) reflect.describe(world, T);
    if (@hasDecl(T, "brief")) describe(world, ecs.id(T), T.brief);
}

extern fn ecs_doc_set_brief(world: *ecs.world_t, entity: ecs.entity_t, description: ?[*:0]const u8) void;

/// Says in a line what `entity` is, for the Explorer; nothing in other builds.
pub fn describe(world: *ecs.world_t, entity: ecs.entity_t, brief: [:0]const u8) void {
    if (!config.explorer) return;
    ecs_doc_set_brief(world, entity, brief);
}

/// Sets component `T` on `entity` to `val`.
pub fn set(world: *ecs.world_t, entity: ecs.entity_t, comptime T: type, val: T) void {
    setId(world, entity, ecs.id(T), T, val);
}

/// `set` by ID, for a component of flecs' own, whose ID zflecs doesn't know.
pub fn setId(world: *ecs.world_t, entity: ecs.entity_t, component_id: ecs.id_t, comptime T: type, val: T) void {
    ecs_set_id(world, entity, component_id, @sizeOf(T), &val);
}

/// `set` for the pair `(T, target)`, with `T`'s data.
pub fn setPair(world: *ecs.world_t, entity: ecs.entity_t, comptime T: type, target: ecs.entity_t, val: T) void {
    setId(world, entity, ecs.pair(ecs.id(T), target), T, val);
}

pub const SystemOptions = struct {
    /// Query terms after the ones `f`'s parameters give; read them with `ecs.field`.
    terms: []const ecs.term_t = &.{},
    /// Shared data for the system, read back as `it.ctx`. Workers read it
    /// concurrently, so it must not change while `ecs.progress` runs.
    ctx: ?*const anyopaque = null,
};

/// zflecs' `ADD_SYSTEM_WITH_FILTERS`, plus `multi_threaded` (which it can't
/// set) and a context pointer: every system may split across
/// `ecs.set_threads` workers, so it must write only the entities it iterates
/// and make structural changes through `it.world`.
pub fn addSystem(world: *ecs.world_t, name: [*:0]const u8, phase: ecs.entity_t, comptime f: anytype, opts: SystemOptions) void {
    var desc = ecs.SYSTEM_DESC_WITH_FILTERS(f, opts.terms);
    desc.phase = phase;
    desc.multi_threaded = true;
    desc.ctx = @constCast(opts.ctx); // flecs' C field isn't const; systems only read it
    _ = ecs.SYSTEM(world, name, &desc);
}

const std = @import("std");

const Counter = struct { n: u32 };
const Tally = struct { n: u32 };

fn bump(counters: []Counter) void {
    for (counters) |*c| c.n += 1;
}

test "set and setPair store the value" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    component(world, Counter);
    component(world, Tally);
    const e = ecs.new_id(world);
    const target = ecs.new_id(world);
    set(world, e, Counter, .{ .n = 3 });
    setPair(world, e, Tally, target, .{ .n = 5 });
    try std.testing.expectEqual(@as(u32, 3), ecs.get(world, e, Counter).?.n);
    try std.testing.expectEqual(@as(u32, 5), ecs.get_pair(world, e, ecs.id(Tally), target, Tally).?.n);
}

test "addSystem runs once per progress in its phase" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    component(world, Counter);
    addSystem(world, "bump", ecs.OnUpdate, bump, .{});
    const e = ecs.new_id(world);
    set(world, e, Counter, .{ .n = 0 });
    for (0..3) |_| _ = ecs.progress(world, 1.0 / 60.0);
    try std.testing.expectEqual(@as(u32, 3), ecs.get(world, e, Counter).?.n);
}

fn bumpBy(it: *ecs.iter_t, counters: []Counter) void {
    const by: *const u32 = @ptrCast(@alignCast(it.ctx.?));
    for (counters) |*c| c.n += by.*;
}

test "addSystem passes ctx through to the system" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    component(world, Counter);
    const by: u32 = 7;
    addSystem(world, "bump_by", ecs.OnUpdate, bumpBy, .{ .ctx = &by });
    const e = ecs.new_id(world);
    set(world, e, Counter, .{ .n = 0 });
    _ = ecs.progress(world, 1.0 / 60.0);
    try std.testing.expectEqual(@as(u32, 7), ecs.get(world, e, Counter).?.n);
}
