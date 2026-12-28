//! Dig bursts on the ECS: one entity per `core.DigBurst`, aged at fixed
//! steps and deleted once its chips are gone. Rendering reads `Burst` and
//! interpolates its age like the eye (`FixedClock.alpha`).
const std = @import("std");
const ecs = @import("zflecs");
const core = @import("core");
const flecs = @import("flecs.zig");

pub const Burst = struct {
    shape: core.DigBurst,
    /// Seconds since the dig, at the latest step.
    age: f32 = 0,
    /// The same, one step earlier.
    prev_age: f32 = 0,

    /// Age `alpha` (`FixedClock.alpha`) of the way from the previous step to the latest.
    pub fn ageAt(b: Burst, alpha: f32) f32 {
        return std.math.lerp(b.prev_age, b.age, alpha);
    }
};

pub fn register(world: *ecs.world_t) void {
    flecs.component(world, Burst);
    flecs.addSystem(world, "age_bursts", ecs.OnUpdate, age, .{});
}

/// Starts a burst; call between steps.
pub fn spawn(world: *ecs.world_t, shape: core.DigBurst) ecs.entity_t {
    const e = ecs.new_id(world);
    flecs.set(world, e, Burst, .{ .shape = shape });
    return e;
}

/// Deletes every burst; call between steps.
pub fn clear(world: *ecs.world_t) void {
    ecs.delete_with(world, ecs.id(Burst));
}

/// Ages each burst one step and deletes those whose chips are gone (the
/// step after `lifetime`, so the last frames still interpolate up to it).
fn age(it: *ecs.iter_t, bursts: []Burst) void {
    for (bursts, it.entities()) |*b, e| {
        if (b.age >= core.DigBurst.lifetime) {
            ecs.delete(it.world, e);
            continue;
        }
        b.prev_age = b.age;
        b.age += it.delta_time;
    }
}

const testing = std.testing;

test "a burst ages one step at a time and is deleted after its lifetime" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    const rim: [6]core.Vec3 = @splat(.zero);
    const e = spawn(world, .init(rim, 0, 1));
    const dt = core.FixedClock.step_dt;
    _ = ecs.progress(world, dt);
    const b = ecs.get(world, e, Burst).?;
    try testing.expectApproxEqAbs(dt, b.age, 1e-6);
    try testing.expectEqual(0, b.prev_age);
    try testing.expectApproxEqAbs(dt / 2, b.ageAt(0.5), 1e-6);
    const steps: usize = @intFromFloat(@ceil(core.DigBurst.lifetime / dt));
    for (1..steps) |_| _ = ecs.progress(world, dt);
    try testing.expect(ecs.is_alive(world, e));
    try testing.expect(ecs.get(world, e, Burst).?.age >= core.DigBurst.lifetime - 1e-4);
    for (0..2) |_| _ = ecs.progress(world, dt);
    try testing.expect(!ecs.is_alive(world, e));
}

test "cleared bursts are gone" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    const rim: [6]core.Vec3 = @splat(.zero);
    const a = spawn(world, .init(rim, 0, 1));
    const b = spawn(world, .init(rim, 0, 2));
    clear(world);
    try testing.expect(!ecs.is_alive(world, a) and !ecs.is_alive(world, b));
}
