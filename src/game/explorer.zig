//! The server the Flecs Explorer (https://www.flecs.dev/explorer) talks to,
//! in `-Dexplorer` builds; in others these functions do nothing. It answers
//! from inside the ECS, on this machine only: a page there can read and change
//! every entity.
const std = @import("std");
const ecs = @import("zflecs");
const core = @import("core");
const config = @import("config");
const flecs = @import("flecs.zig");

/// Whether this build serves the Explorer.
pub const enabled = config.explorer;

/// Flecs' default, which the Explorer page tries by itself.
const port = 27750;

// zflecs' own ID for `EcsRest` is 0, so `flecs.set` can't take it.
extern const FLECS_IDEcsRestID_: ecs.entity_t;
extern fn ecs_run(world: *ecs.world_t, system: ecs.entity_t, delta_time: ecs.ftime_t, param: ?*anyopaque) ecs.entity_t;

/// Starts the server.
pub fn start(world: *ecs.world_t) void {
    if (!config.explorer) return;
    _ = ecs.import_c(world, ecs.FlecsRestImport, "FlecsRest");
    _ = ecs.import_c(world, ecs.FlecsStatsImport, "FlecsStats");
    var address = "127.0.0.1".*; // flecs copies it
    flecs.setId(world, FLECS_IDEcsRestID_, FLECS_IDEcsRestID_, ecs.EcsRest, .{ .port = port, .ipaddr = &address });
    std.log.info("explorer: open https://www.flecs.dev/explorer on this machine (port {d})", .{port});
}

/// Answers the Explorer while the world stands still. `ecs.progress` does it
/// itself, so call this in frames that take no steps; no other system runs.
pub fn answer(world: *ecs.world_t) void {
    if (!config.explorer) return;
    const dequeue = ecs.lookup(world, "flecs.rest.DequeueRest");
    if (dequeue == 0) return; // `start` wasn't called
    const dt = core.FixedClock.step_dt; // any but 0 does
    // The server goes by flecs' own clock, which only a frame moves on.
    _ = ecs.frame_begin(world, dt);
    defer ecs.frame_end(world);
    _ = ecs_run(world, dequeue, dt, null);
}

const testing = std.testing;

const Counter = struct { n: u32 };

fn bump(counters: []Counter) void {
    for (counters) |*c| c.n += 1;
}

test "answering runs no system of the game" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    flecs.component(world, Counter);
    flecs.addSystem(world, "bump", ecs.OnUpdate, bump, .{});
    const e = ecs.new_id(world);
    flecs.set(world, e, Counter, .{ .n = 0 });
    answer(world);
    try testing.expectEqual(0, ecs.get(world, e, Counter).?.n);
    _ = ecs.progress(world, core.FixedClock.step_dt); // and the world still steps after it
    try testing.expectEqual(1, ecs.get(world, e, Counter).?.n);
}
