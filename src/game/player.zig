//! The player: components, the two systems that steer and walk it at fixed
//! steps, and `spawn`. Input lives in the exe and only writes `Intent`.
const std = @import("std");
const ecs = @import("zflecs");
const core = @import("core");
const flecs = @import("flecs.zig");

const Vec3 = core.Vec3;
const motion = core.motion;

pub const eye_height = core.ground.eye_height;
/// How the player moves and reaches, changeable while the game runs: a
/// component on its own entity, so there is one (`tuning`). 1 world unit = 1 m.
pub const Tuning = struct {
    /// m/s.
    walk_speed: f32 = 4.5,
    /// Steepest climb allowed, rise over run (1 = 45°). Downhill is never limited.
    max_climb: f32 = 1.0,
    /// Eye smoothing rate (1/s): how fast the eye follows the ground up and down
    /// between hexes. Higher is stiffer.
    eye_rate: f32 = 12,
    /// How far the shovel reaches from the eye, m.
    reach: f32 = 1.8 * core.world.hex_size,

    /// The least and most each may be; `tuning` keeps to them. The renderer
    /// counts on the most of `walk_speed` and `reach` (`render/chips.zig`,
    /// `render/outline.zig`).
    pub const ranges = .{
        .walk_speed = [2]f32{ 0, 8 },
        .max_climb = [2]f32{ 0, 5 },
        .eye_rate = [2]f32{ 1, 60 },
        .reach = [2]f32{ 0, 10 },
    };

    /// These, each within its range.
    fn inRange(t: Tuning) Tuning {
        var out = t;
        inline for (@typeInfo(Tuning).@"struct".field_names) |name| {
            const range = @field(ranges, name);
            @field(out, name) = std.math.clamp(@field(t, name), range[0], range[1]);
        }
        return out;
    }
};

/// The tuning as it is now, within its ranges; the defaults if someone deleted
/// it. Safe in systems, which only read it.
pub fn tuning(world: *const ecs.world_t) Tuning {
    const t = ecs.get(world, ecs.id(Tuning), Tuning) orelse return .{};
    return t.inRange();
}

/// Marks the player entity.
pub const Player = struct {};

/// Where the feet are: on the ground, always.
pub const Position = struct { at: Vec3 };

/// Horizontal walking velocity, m/s, from `Intent` and `Look`.
pub const Velocity = struct { x: f32 = 0, z: f32 = 0 };

/// View direction, radians (see `core.motion`).
pub const Look = struct { yaw: f32 = 0, pitch: f32 = 0 };

/// Smoothed eye height (world y).
pub const Eye = struct { y: f32 };

/// Last step's position and eye, so rendering can interpolate (`FixedClock.alpha`).
pub const Previous = struct { at: Vec3, eye_y: f32 };

/// What the player wants this step; written by the exe from mouse, keys and
/// gamepad, read by `steer`.
pub const Intent = struct {
    /// Walk input, -1..1: x is right, y is forward.
    walk: [2]f32 = .{ 0, 0 },
    /// Look change (yaw, pitch) in radians not yet applied, e.g. mouse motion.
    /// The next step applies it all and clears it.
    look_delta: [2]f32 = .{ 0, 0 },
    /// Look speed (yaw, pitch) in radians per second, e.g. a stick.
    look_rate: [2]f32 = .{ 0, 0 },
};

/// What `walk` reads: the ground, the trunks and shrooms standing on it, and the
/// undergrowth.
pub const Surroundings = struct {
    ground: core.ground.Ground,
    blockers: *const core.Blockers,
    brush: *const core.Brush,
};

pub fn register(world: *ecs.world_t, around: *const Surroundings) void {
    ecs.TAG(world, Player);
    flecs.component(world, Tuning);
    flecs.set(world, ecs.id(Tuning), Tuning, .{});
    flecs.component(world, Position);
    flecs.component(world, Velocity);
    flecs.component(world, Look);
    flecs.component(world, Eye);
    flecs.component(world, Previous);
    flecs.component(world, Intent);
    flecs.addSystem(world, "steer", ecs.PreUpdate, steer, .{});
    // around is only read: safe on any worker.
    flecs.addSystem(world, "walk", ecs.OnUpdate, walk, .{ .ctx = around });
}

/// The player entity's name. Not `player`: that is the scope flecs makes for
/// this file's components (`player.Position`).
pub const entity_name = "the_player";

/// Spawns the player standing at `at` (on the ground), looking along `yaw`.
pub fn spawn(world: *ecs.world_t, at: Vec3, yaw: f32) ecs.entity_t {
    const e = ecs.set_name(world, ecs.new_id(world), entity_name);
    ecs.add(world, e, Player);
    place(world, e, at, yaw);
    return e;
}

/// Puts the player down standing still at `at` (on the ground), looking
/// level along `yaw`, with no trace of where they were: the eye doesn't glide.
pub fn place(world: *ecs.world_t, e: ecs.entity_t, at: Vec3, yaw: f32) void {
    flecs.set(world, e, Position, .{ .at = at });
    flecs.set(world, e, Velocity, .{});
    flecs.set(world, e, Look, .{ .yaw = yaw });
    flecs.set(world, e, Eye, .{ .y = at.y + eye_height });
    flecs.set(world, e, Previous, .{ .at = at, .eye_y = at.y + eye_height });
    flecs.set(world, e, Intent, .{});
}

/// What the player sees: eye position and unit view direction.
pub const View = struct { eye: Vec3, dir: Vec3 };

/// The player's view, the eye interpolated `alpha` (`FixedClock.alpha`) of
/// the way from the previous step to the latest one. Look isn't
/// interpolated: it would make the mouse lag. Mouse motion not yet applied
/// by a step is added, so frames between steps (displays over 60 Hz) still
/// turn smoothly.
pub fn view(world: *ecs.world_t, e: ecs.entity_t, alpha: f32) View {
    const pos = ecs.get(world, e, Position).?.at;
    const prev = ecs.get(world, e, Previous).?;
    const look = ecs.get(world, e, Look).?;
    var eye = prev.at.lerp(pos, alpha);
    eye.y = std.math.lerp(prev.eye_y, ecs.get(world, e, Eye).?.y, alpha);
    const pending = ecs.get(world, e, Intent).?.look_delta;
    return .{ .eye = eye, .dir = motion.lookDir(look.yaw + pending[0], motion.clampPitch(look.pitch + pending[1])) };
}

/// Applies look input, then turns walk input into a velocity along the view.
fn steer(it: *ecs.iter_t, intents: []Intent, looks: []Look, vels: []Velocity) void {
    const speed = tuning(it.world).walk_speed;
    for (intents, looks, vels) |*in, *look, *vel| {
        look.yaw += in.look_delta[0] + in.look_rate[0] * it.delta_time;
        look.yaw = @mod(look.yaw, std.math.tau); // keep precision over long sessions
        look.pitch = motion.clampPitch(look.pitch + in.look_delta[1] + in.look_rate[1] * it.delta_time);
        in.look_delta = .{ 0, 0 };
        const v = motion.walkVelocity(look.yaw, in.walk[0], in.walk[1], speed);
        vel.* = .{ .x = v[0], .z = v[1] };
    }
}

/// Moves along the velocity under the ground rule, round the shrooms
/// (`core.ground.walk` with `core.Blockers`, standing head), slower through the
/// undergrowth (`core.Brush`), and smooths the eye.
fn walk(it: *ecs.iter_t, positions: []Position, prevs: []Previous, eyes: []Eye, vels: []const Velocity) void {
    const around: *const Surroundings = @ptrCast(@alignCast(it.ctx.?));
    const tune = tuning(it.world);
    const dt = it.delta_time;
    for (positions, prevs, eyes, vels) |*pos, *prev, *eye, vel| {
        prev.* = .{ .at = pos.at, .eye_y = eye.y };
        const run = dt * around.brush.paceAt(pos.at.x, pos.at.z);
        pos.at = core.ground.walk(around.ground, pos.at, vel.x * run, vel.z * run, tune.max_climb, around.blockers, core.ground.head_height);
        eye.y = motion.approach(eye.y, pos.at.y + eye_height, tune.eye_rate, dt);
    }
}

const testing = std.testing;
const walk_speed = (Tuning{}).walk_speed;

/// Test ground: level at 0 for x < 1, a wall-high step of `step` beyond.
const Step = struct {
    step: f32,
    pub fn heightAt(self: *const Step, x: f32, _: f32) ?f32 {
        return if (x < 1) 0 else self.step;
    }
    fn around(self: *const Step) Surroundings {
        return .{ .ground = .of(Step, self), .blockers = &no_blockers, .brush = &no_brush };
    }
};

const no_blockers: core.Blockers = .init(testing.allocator);
const no_brush: core.Brush = .init(testing.allocator);

fn testWorld(around: *const Surroundings) *ecs.world_t {
    const world = ecs.init();
    register(world, around);
    return world;
}

const step_dt = core.FixedClock.step_dt;

test "walks forward at walk_speed along the view" {
    const s: Step = .{ .step = 0 };
    const g = s.around();
    const world = testWorld(&g);
    defer _ = ecs.fini(world);
    // yaw π/2 looks along +x.
    const e = spawn(world, .{ .x = -10, .y = 0, .z = 0 }, std.math.pi / 2.0);
    ecs.get_mut(world, e, Intent).?.walk = .{ 0, 1 };
    for (0..60) |_| _ = ecs.progress(world, step_dt);
    const at = ecs.get(world, e, Position).?.at;
    try testing.expectApproxEqAbs(-10 + walk_speed, at.x, 1e-3);
    try testing.expectApproxEqAbs(0, at.z, 1e-3);
    const prev = ecs.get(world, e, Previous).?.at;
    try testing.expectApproxEqAbs(walk_speed * step_dt, at.x - prev.x, 1e-4);
}

test "tuning: a change shows at the next step, kept in range; deleted, it's the defaults" {
    const s: Step = .{ .step = 0 };
    const g = s.around();
    const world = testWorld(&g);
    defer _ = ecs.fini(world);
    try testing.expectEqual(Tuning{}, tuning(world));
    try testing.expectEqual(Tuning{}, (Tuning{}).inRange());
    const e = spawn(world, .{ .x = -10, .y = 0, .z = 0 }, std.math.pi / 2.0);
    ecs.get_mut(world, e, Intent).?.walk = .{ 0, 1 };
    flecs.set(world, ecs.id(Tuning), Tuning, .{ .walk_speed = 2 });
    _ = ecs.progress(world, step_dt);
    try testing.expectApproxEqAbs(-10 + 2 * step_dt, ecs.get(world, e, Position).?.at.x, 1e-5);
    flecs.set(world, ecs.id(Tuning), Tuning, .{ .walk_speed = 1e9, .reach = -1 });
    try testing.expectEqual(Tuning{ .walk_speed = Tuning.ranges.walk_speed[1], .reach = 0 }, tuning(world));
    ecs.remove(world, ecs.id(Tuning), Tuning);
    try testing.expectEqual(Tuning{}, tuning(world));
}

test "a step up that's too steep stops the player; the eye stays level" {
    const s: Step = .{ .step = 1 }; // 1 m in one sample: far steeper than max_climb
    const g = s.around();
    const world = testWorld(&g);
    defer _ = ecs.fini(world);
    const e = spawn(world, .{ .x = 0, .y = 0, .z = 0 }, std.math.pi / 2.0);
    ecs.get_mut(world, e, Intent).?.walk = .{ 0, 1 };
    for (0..60) |_| _ = ecs.progress(world, step_dt);
    const at = ecs.get(world, e, Position).?.at;
    try testing.expect(at.x < 1);
    try testing.expectEqual(0, at.y);
    try testing.expectApproxEqAbs(eye_height, ecs.get(world, e, Eye).?.y, 1e-5);
}

test "dropping down a step is allowed; the eye follows smoothly" {
    const s: Step = .{ .step = -1 };
    const g = s.around();
    const world = testWorld(&g);
    defer _ = ecs.fini(world);
    const e = spawn(world, .{ .x = 0.99, .y = 0, .z = 0 }, std.math.pi / 2.0);
    ecs.get_mut(world, e, Intent).?.walk = .{ 0, 1 };
    _ = ecs.progress(world, step_dt);
    try testing.expectEqual(-1, ecs.get(world, e, Position).?.at.y);
    const eye1 = ecs.get(world, e, Eye).?.y;
    try testing.expect(eye1 < eye_height and eye1 > eye_height - 1); // part way down
    for (0..120) |_| _ = ecs.progress(world, step_dt);
    try testing.expectApproxEqAbs(eye_height - 1, ecs.get(world, e, Eye).?.y, 1e-3);
}

test "placed anew: there at once, still and level" {
    const s: Step = .{ .step = 0 };
    const g = s.around();
    const world = testWorld(&g);
    defer _ = ecs.fini(world);
    const e = spawn(world, .{ .x = -10, .y = 0, .z = 0 }, 1);
    ecs.get_mut(world, e, Intent).?.* = .{ .walk = .{ 0, 1 }, .look_delta = .{ 0, 0.5 } };
    for (0..10) |_| _ = ecs.progress(world, step_dt);
    place(world, e, .{ .x = -50, .y = 0, .z = 3 }, 0);
    for ([_]f32{ 0, 1 }) |alpha|
        try testing.expectEqual(Vec3{ .x = -50, .y = eye_height, .z = 3 }, view(world, e, alpha).eye);
    _ = ecs.progress(world, step_dt);
    try testing.expectEqual(Vec3{ .x = -50, .y = 0, .z = 3 }, ecs.get(world, e, Position).?.at);
    try testing.expectEqual(Look{}, ecs.get(world, e, Look).?.*);
}

test "look: delta applied once, rate per second, pitch clamped" {
    const s: Step = .{ .step = 0 };
    const g = s.around();
    const world = testWorld(&g);
    defer _ = ecs.fini(world);
    const e = spawn(world, .{ .x = -10, .y = 0, .z = 0 }, 0);
    ecs.get_mut(world, e, Intent).?.look_delta = .{ 0.5, 10 };
    for (0..3) |_| _ = ecs.progress(world, step_dt);
    var look = ecs.get(world, e, Look).?.*;
    try testing.expectApproxEqAbs(0.5, look.yaw, 1e-6);
    try testing.expectEqual(motion.max_pitch, look.pitch);
    ecs.get_mut(world, e, Intent).?.look_rate = .{ 1, 0 };
    for (0..60) |_| _ = ecs.progress(world, step_dt);
    look = ecs.get(world, e, Look).?.*;
    try testing.expectApproxEqAbs(1.5, look.yaw, 1e-3);
}

test "no ground ahead: the player stays put" {
    const Edge = struct {
        pub fn heightAt(_: *const @This(), x: f32, _: f32) ?f32 {
            return if (x < 0) 0 else null;
        }
    };
    const g: Surroundings = .{ .ground = .of(Edge, &.{}), .blockers = &no_blockers, .brush = &no_brush };
    const world = testWorld(&g);
    defer _ = ecs.fini(world);
    const e = spawn(world, .{ .x = -0.01, .y = 0, .z = 0 }, std.math.pi / 2.0);
    ecs.get_mut(world, e, Intent).?.walk = .{ 0, 1 };
    for (0..10) |_| _ = ecs.progress(world, step_dt);
    try testing.expectEqual(-0.01, ecs.get(world, e, Position).?.at.x);
}

test "view interpolates the eye between steps and looks along Look" {
    const s: Step = .{ .step = 0 };
    const g = s.around();
    const world = testWorld(&g);
    defer _ = ecs.fini(world);
    const e = spawn(world, .{ .x = -10, .y = 0, .z = 0 }, std.math.pi / 2.0);
    ecs.get_mut(world, e, Intent).?.walk = .{ 0, 1 };
    _ = ecs.progress(world, step_dt);
    const half = view(world, e, 0.5);
    try testing.expectApproxEqAbs(-10 + walk_speed * step_dt / 2, half.eye.x, 1e-5);
    try testing.expectApproxEqAbs(eye_height, half.eye.y, 1e-5);
    try testing.expectApproxEqAbs(1, half.dir.x, 1e-6);
    try testing.expectApproxEqAbs(-10 + walk_speed * step_dt, view(world, e, 1).eye.x, 1e-5);
}

test "view shows look input that no step has applied yet" {
    const s: Step = .{ .step = 0 };
    const g = s.around();
    const world = testWorld(&g);
    defer _ = ecs.fini(world);
    const e = spawn(world, .{ .x = 0, .y = 0, .z = 0 }, 0);
    ecs.get_mut(world, e, Intent).?.look_delta = .{ std.math.pi / 2.0, 0 };
    try testing.expectApproxEqAbs(1, view(world, e, 0).dir.x, 1e-6);
    _ = ecs.progress(world, step_dt); // applied once, not twice
    try testing.expectApproxEqAbs(1, view(world, e, 0).dir.x, 1e-6);
}

test "walk stops at a youth's cap" {
    const s: Step = .{ .step = 0 };
    var blockers: core.Blockers = .init(testing.allocator);
    defer blockers.deinit();
    const youth: core.Shroom = .forTest(.youth, -8, 0, 0.2, 0.4, 0.5, 0.8);
    try blockers.set(core.streaming.chunkAt(-8, 0), &.{}, &.{youth});
    const g: Surroundings = .{ .ground = .of(Step, &s), .blockers = &blockers, .brush = &no_brush };
    const world = testWorld(&g);
    defer _ = ecs.fini(world);
    const e = spawn(world, .{ .x = -10, .y = 0, .z = 0 }, std.math.pi / 2.0);
    ecs.get_mut(world, e, Intent).?.walk = .{ 0, 1 };
    for (0..60) |_| _ = ecs.progress(world, step_dt);
    try testing.expectApproxEqAbs(-8 - 0.4 * @sqrt(3.0) / 2.0 - core.ground.body_radius, ecs.get(world, e, Position).?.at.x, 1e-3);
}

test "undergrowth slows the player but doesn't stop them" {
    const s: Step = .{ .step = 0 };
    var brush: core.Brush = .init(testing.allocator);
    defer brush.deinit();
    try brush.set(core.streaming.chunkAt(-8, 0), &.{.{ .x = -8, .z = 0, .r = 1 }});
    var g = s.around();
    g.brush = &brush;
    const world = testWorld(&g);
    defer _ = ecs.fini(world);
    const e = spawn(world, .{ .x = -8, .y = 0, .z = 0 }, std.math.pi / 2.0);
    ecs.get_mut(world, e, Intent).?.walk = .{ 0, 1 };
    _ = ecs.progress(world, step_dt);
    try testing.expectApproxEqAbs(-8 + core.Brush.pace * walk_speed * step_dt, ecs.get(world, e, Position).?.at.x, 1e-4);
    for (0..59) |_| _ = ecs.progress(world, step_dt);
    // Through it, and at full speed again.
    try testing.expect(ecs.get(world, e, Position).?.at.x > -7);
    const now = ecs.get(world, e, Position).?.at.x;
    try testing.expectApproxEqAbs(walk_speed * step_dt, now - ecs.get(world, e, Previous).?.at.x, 1e-4);
}
