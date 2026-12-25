//! The ground rule: where the walker stands and which steps it may take.
//!
//! The ground is the terrain's own triangles: a hex face is flat at the cell's
//! height, and a gap quad (or junction tri) between cells is interpolated
//! across, exactly as it is drawn. A step that climbs steeper than
//! `max_climb` (rise over run) is refused; going down is always allowed, so
//! the walker can always slide down what it cannot climb (issue #1).
const std = @import("std");
const Vec3 = @import("vec.zig").Vec3;
const Tri = @import("Chunk.zig").Tri;
const Hex = @import("Hex.zig");
const world = @import("world.zig");

/// The player's eye above the ground, in metres.
pub const eye_height: f32 = 1.7;
/// Top of a standing player's head above the ground, in metres. Scenery
/// that the player walks under clears it (`Species`).
pub const head_height: f32 = 1.85;
/// Top of a crouching player's head: the crouch to come. Scenery that the
/// player crouches under clears it.
pub const crouch_head_height: f32 = 1.0;
/// The player's body seen from above, a circle round the feet: how close
/// it gets to what blocks it (`Blockers`).
pub const body_radius: f32 = 0.3;

comptime {
    std.debug.assert(crouch_head_height < eye_height and eye_height < head_height);
}

/// Ground height lookup, so the rule runs on terrain, test planes or
/// anything else. `heightAt` is null where there is no ground (off the
/// world, or a chunk that isn't loaded): the walker never steps there.
pub const Ground = struct {
    ctx: *const anyopaque,
    heightAtFn: *const fn (ctx: *const anyopaque, x: f32, z: f32) ?f32,

    pub fn heightAt(g: Ground, x: f32, z: f32) ?f32 {
        return g.heightAtFn(g.ctx, x, z);
    }

    /// `ptr` as a Ground: `T` has `fn heightAt(*const T, f32, f32) ?f32`.
    /// `ptr` must outlive the Ground.
    pub fn of(comptime T: type, ptr: *const T) Ground {
        return .{ .ctx = ptr, .heightAtFn = struct {
            fn f(ctx: *const anyopaque, x: f32, z: f32) ?f32 {
                const self: *const T = @ptrCast(@alignCast(ctx));
                return self.heightAt(x, z);
            }
        }.f };
    }
};

/// Points this close outside a triangle (barycentric weight) still count as
/// on it, so float error on a shared edge never opens a crack between tris.
const edge_tolerance = 1e-4;

/// Height of `t` above world point `x`, `z`, or null if the point is outside
/// the triangle seen from above (or the triangle is edge-on).
pub fn heightInTri(t: Tri, x: f32, z: f32) ?f32 {
    const e1x = t.b.x - t.a.x;
    const e1z = t.b.z - t.a.z;
    const e2x = t.c.x - t.a.x;
    const e2z = t.c.z - t.a.z;
    const det = e1x * e2z - e2x * e1z;
    if (@abs(det) < 1e-9) return null;
    const px = x - t.a.x;
    const pz = z - t.a.z;
    const u = (px * e2z - e2x * pz) / det; // weight of b
    const v = (e1x * pz - px * e1z) / det; // weight of c
    if (u < -edge_tolerance or v < -edge_tolerance or u + v > 1 + edge_tolerance) return null;
    return t.a.y + u * (t.b.y - t.a.y) + v * (t.c.y - t.a.y);
}

/// Whether a step that moves `run` metres sideways from height `from_y` to
/// `to_y` may be taken: never steeper uphill than `max_climb`, any slope down.
pub fn stepAllowed(from_y: f32, to_y: f32, run: f32, max_climb: f32) bool {
    return to_y - from_y <= max_climb * run;
}

/// Moves `pos` (standing on the ground) by `dx`, `dz` and puts it on the
/// ground there. Each move tried is first pushed out of what blocks the
/// walker (`blockers.pushOut`), so it slides round a shroom. A refused step
/// tries each axis alone, so the walker slides along a cliff instead of
/// sticking to it; if both are refused it stays. A step uphill that lifts the
/// head deep into something hanging there is refused too: the next one would
/// throw the walker out to its side.
/// @param g {Ground} the ground walked on.
/// @param pos {Vec3} the feet, on the ground.
/// @param dx {f32} the move along x, m.
/// @param dz {f32} the move along z, m.
/// @param max_climb {f32} the steepest climb, rise over run.
/// @param blockers {anytype} has `pushOut(x, z, feet, head) [2]f32`:
///   `Blockers`, or `no_blockers`.
/// @param head {f32} the head's height above the feet, m.
/// @returns {Vec3} the feet after the move, on the ground.
pub fn walk(g: Ground, pos: Vec3, dx: f32, dz: f32, max_climb: f32, blockers: anytype, head: f32) Vec3 {
    const tries = [_][2]f32{ .{ dx, dz }, .{ dx, 0 }, .{ 0, dz } };
    for (tries) |d| {
        const p = blockers.pushOut(pos.x + d[0], pos.z + d[1], pos.y, head);
        const run = std.math.hypot(p[0] - pos.x, p[1] - pos.z);
        if (run == 0) continue;
        const y = g.heightAt(p[0], p[1]) orelse continue;
        if (!stepAllowed(pos.y, y, run, max_climb)) continue;
        const free = blockers.pushOut(p[0], p[1], y, head);
        if (std.math.hypot(free[0] - p[0], free[1] - p[1]) > std.math.hypot(dx, dz) + 1e-3) continue;
        return .{ .x = p[0], .y = y, .z = p[1] };
    }
    return pos;
}

/// Where the player starts: the centre of the cell nearest the origin that no
/// blocker reaches, on its ground.
/// @param blockers {anytype} as for `walk`.
/// @returns {?Vec3} the origin itself if every cell near it is blocked; null
///   with no ground there.
pub fn spawnPoint(g: Ground, blockers: anytype) ?Vec3 {
    var buf: [Hex.rangeCount(spawn_rings)]Hex = undefined;
    for (Hex.zero.spiral(spawn_rings, &buf)) |c| {
        const at = c.toWorld(world.hex_size);
        const y = g.heightAt(at[0], at[1]) orelse continue;
        const free = blockers.pushOut(at[0], at[1], y, head_height);
        if (free[0] == at[0] and free[1] == at[1]) return .{ .x = at[0], .y = y, .z = at[1] };
    }
    return .{ .x = 0, .y = g.heightAt(0, 0) orelse return null, .z = 0 };
}
/// How far from the origin `spawnPoint` looks, in cells.
const spawn_rings = 3;

/// Nothing to walk round: `walk`'s `blockers` where nothing blocks.
pub const no_blockers = struct {
    pub fn pushOut(_: @This(), x: f32, z: f32, _: f32, _: f32) [2]f32 {
        return .{ x, z };
    }
}{};

const testing = std.testing;

/// Test ground: a step function along x. Level at 0 for x < 0, a ramp of
/// slope `ramp` from x = 0 to x = 1, level beyond; nothing past |z| > 10.
const Ramp = struct {
    ramp: f32,

    pub fn heightAt(self: *const Ramp, x: f32, z: f32) ?f32 {
        if (@abs(z) > 10) return null;
        return self.ramp * std.math.clamp(x, 0, 1);
    }

    fn ground(self: *const Ramp) Ground {
        return .of(Ramp, self);
    }
};

test "heightInTri interpolates inside and refuses outside" {
    const t: Tri = .{
        .a = .{ .x = 0, .y = 0, .z = 0 },
        .b = .{ .x = 1, .y = 1, .z = 0 },
        .c = .{ .x = 0, .y = 2, .z = 1 },
    };
    try testing.expectApproxEqAbs(0, heightInTri(t, 0, 0).?, 1e-6);
    try testing.expectApproxEqAbs(1, heightInTri(t, 1, 0).?, 1e-6);
    try testing.expectApproxEqAbs(2, heightInTri(t, 0, 1).?, 1e-6);
    try testing.expectApproxEqAbs(0.75, heightInTri(t, 0.25, 0.25).?, 1e-6);
    try testing.expectApproxEqAbs(1.5, heightInTri(t, 0.5, 0.5).?, 1e-6); // on the b–c edge
    try testing.expectEqual(null, heightInTri(t, 0.6, 0.6));
    try testing.expectEqual(null, heightInTri(t, -0.1, 0.5));
    // Winding doesn't matter.
    try testing.expectApproxEqAbs(0.75, heightInTri(.{ .a = t.a, .b = t.c, .c = t.b }, 0.25, 0.25).?, 1e-6);
    // Edge-on (vertical) triangles have no height.
    const wall: Tri = .{ .a = t.a, .b = .{ .x = 1, .y = 0, .z = 0 }, .c = .{ .x = 1, .y = 5, .z = 0 } };
    try testing.expectEqual(null, heightInTri(wall, 0.5, 0));
}

test "stepAllowed: capped uphill, any downhill" {
    try testing.expect(stepAllowed(0, 0, 0.1, 1));
    try testing.expect(stepAllowed(0, 0.1, 0.1, 1)); // exactly max_climb
    try testing.expect(!stepAllowed(0, 0.11, 0.1, 1));
    try testing.expect(stepAllowed(5, 0, 0.1, 1)); // a cliff down is fine
}

test "walk climbs a gentle ramp and stands on it" {
    const r: Ramp = .{ .ramp = 0.5 };
    const p = walk(r.ground(), .{ .x = 0.25, .y = 0.125, .z = 0 }, 0.1, 0, 1, no_blockers, head_height);
    try testing.expectApproxEqAbs(0.35, p.x, 1e-6);
    try testing.expectApproxEqAbs(0.175, p.y, 1e-6);
}

test "walk refuses a steep ramp but slides along it, and down it" {
    const r: Ramp = .{ .ramp = 3 };
    const start: Vec3 = .{ .x = 0, .y = 0, .z = 0 };
    try testing.expectEqual(start, walk(r.ground(), start, 0.1, 0, 1, no_blockers, head_height));
    // Diagonal into the cliff: the x part is refused, the z part is kept.
    const slid = walk(r.ground(), start, 0.1, 0.1, 1, no_blockers, head_height);
    try testing.expectEqual(Vec3{ .x = 0, .y = 0, .z = 0.1 }, slid);
    // From the top, stepping down the same slope is allowed.
    const top: Vec3 = .{ .x = 1, .y = 3, .z = 0 };
    const down = walk(r.ground(), top, -0.1, 0, 1, no_blockers, head_height);
    try testing.expectApproxEqAbs(2.7, down.y, 1e-5);
}

test "walk never leaves the ground" {
    const r: Ramp = .{ .ramp = 0 };
    const edge: Vec3 = .{ .x = 0, .y = 0, .z = 10 };
    try testing.expectEqual(edge, walk(r.ground(), edge, 0, 0.1, 1, no_blockers, head_height));
    try testing.expectEqual(edge, walk(r.ground(), edge, 0, 0, 1, no_blockers, head_height)); // no move
}

test "the spawn point is the origin, or the nearest cell free of blockers" {
    const r: Ramp = .{ .ramp = 0 };
    const g: Ground = .of(Ramp, &r);
    try testing.expectEqual(Vec3.zero, spawnPoint(g, no_blockers).?);
    // Blocks all within 1 m of the origin.
    const Post = struct {
        pub fn pushOut(_: @This(), x: f32, z: f32, _: f32, _: f32) [2]f32 {
            return if (std.math.hypot(x, z) < 1) .{ 1, 0 } else .{ x, z };
        }
    };
    const at = spawnPoint(g, Post{}).?;
    try testing.expectEqual(1, Hex.fromWorld(at.x, at.z, world.hex_size).distance(.zero));
    const All = struct {
        pub fn pushOut(_: @This(), x: f32, z: f32, _: f32, _: f32) [2]f32 {
            return .{ x + 1, z };
        }
    };
    try testing.expectEqual(Vec3.zero, spawnPoint(g, All{}).?);
}
