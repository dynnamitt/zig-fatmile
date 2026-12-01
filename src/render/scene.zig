//! World-space drawing: the sky and the loaded terrain, seen through the
//! player's eyes.
const rl = @import("raylib");
const game = @import("game");
const core = @import("core");
const terrain = @import("terrain.zig");
const glsl = @import("glsl.zig");
const Sky = @import("Sky.zig");
const chips = @import("chips.zig");
const stones = @import("stones.zig");
const ecs = @import("zflecs");

const p = game.player;

/// Near/far clip planes (m) at ground level. Near is raised from raylib's
/// 0.01 for depth precision at a distance. Both grow with the camera's
/// height (the debug lift), so the ground stays in view from above.
const near = 0.1;
const far = 1000.0;
const near_per_height = 0.001;
const fovy = 70;

/// Camera for a `game.player.View`.
pub fn camera(v: p.View) rl.Camera3D {
    const target = v.eye.add(v.dir);
    return .{
        .position = .{ .x = v.eye.x, .y = v.eye.y, .z = v.eye.z },
        .target = .{ .x = target.x, .y = target.y, .z = target.z },
        .up = .{ .x = 0, .y = 1, .z = 0 },
        .fovy = fovy,
        .projection = .perspective,
    };
}

/// Draws the world: the terrain pieces in view, the stones on them, the dig
/// bursts' chips at their age `alpha` of the way into the current step, then
/// the sky behind them.
/// @returns {usize} how many terrain and stone meshes were drawn.
pub fn draw(cam: rl.Camera3D, sky: Sky, pieces: []const terrain.Piece, material: rl.Material, stone_pieces: []const stones.Piece, stone_material: stones.Material, world: *ecs.world_t, alpha: f32) usize {
    const height = @max(0, cam.position.y);
    rl.gl.rlSetClipPlanes(@max(near, height * near_per_height), far + height); // read by beginMode3D
    rl.beginMode3D(cam);
    defer rl.endMode3D();
    const view_proj = glsl.viewProj();
    const eye = vec3(cam.position);
    const frustum = terrain.frustumOf(view_proj);
    const n = terrain.draw(pieces, frustum, eye, material) + stones.draw(stone_pieces, frustum, eye, stone_material);
    chips.draw(world, alpha, vec3(cam.target).sub(eye).normalize());
    sky.draw(view_proj);
    return n;
}

/// A raylib vector as a `core.Vec3`.
pub fn vec3(v: rl.Vector3) core.Vec3 {
    return .{ .x = v.x, .y = v.y, .z = v.z };
}
