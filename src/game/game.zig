//! Game state on the ECS: components, systems and `register`. Imports zflecs
//! and core, never raylib, so it runs under `zig build test`. Systems that
//! change state live here (or in files this one imports); rendering only
//! reads the world, so the renderer can be swapped.
const ecs = @import("zflecs");
const core = @import("core");

pub const flecs = @import("flecs.zig");
pub const player = @import("player.zig");
pub const burst = @import("burst.zig");
pub const chunk = @import("chunk.zig");
pub const focus = @import("focus.zig");
pub const explorer = @import("explorer.zig");
pub const reflect = @import("reflect.zig");
pub const tunable = @import("tunable.zig");
pub const params = @import("params.zig");

/// Registers every component and system on `world`. `around` is what the
/// player walks on and round; it must outlive `world` and only change
/// between `ecs.progress` calls.
pub fn register(world: *ecs.world_t, around: *const player.Surroundings) void {
    player.register(world, around);
    params.register(world);
    burst.register(world);
    chunk.register(world);
    focus.register(world);
}

test {
    @import("std").testing.refAllDecls(@This());
}

test "register leaves a world that steps" {
    const Flat = struct {
        pub fn heightAt(_: *const @This(), _: f32, _: f32) ?f32 {
            return 0;
        }
    };
    var blockers: core.Blockers = .init(@import("std").testing.allocator);
    defer blockers.deinit();
    const brush: core.Brush = .init(@import("std").testing.allocator);
    const around: player.Surroundings = .{ .ground = .of(Flat, &.{}), .blockers = &blockers, .brush = &brush };
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world, &around);
    _ = player.spawn(world, core.Vec3.zero, 0);
    try @import("std").testing.expect(ecs.progress(world, core.FixedClock.step_dt));
}
