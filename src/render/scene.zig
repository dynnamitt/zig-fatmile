//! World-space drawing: the sky and the loaded terrain, seen through the
//! player's eyes.
const rl = @import("raylib");
const game = @import("game");
const core = @import("core");
const terrain = @import("terrain.zig");
const glsl = @import("glsl.zig");
const Sky = @import("Sky.zig");
const chips = @import("chips.zig");
const props = @import("props.zig");
const Outline = @import("outline.zig").Outline;
const Ink = @import("Ink.zig");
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
fn camera(v: p.View) rl.Camera3D {
    const target = v.eye.add(v.dir);
    return .{
        .position = .{ .x = v.eye.x, .y = v.eye.y, .z = v.eye.z },
        .target = .{ .x = target.x, .y = target.y, .z = target.z },
        .up = .{ .x = 0, .y = 1, .z = 0 },
        .fovy = fovy,
        .projection = .perspective,
    };
}

/// The view through screen point `at` (px): from the eye, along the ray
/// that pixel shows, for aiming with the mouse.
pub fn viewThrough(v: p.View, at: rl.Vector2) p.View {
    const ray = rl.getScreenToWorldRay(at, camera(v));
    return .{ .eye = v.eye, .dir = .{ .x = ray.direction.x, .y = ray.direction.y, .z = ray.direction.z } };
}

/// Draws the world: the terrain pieces in view, the stones, trees and shrooms on
/// them, the dig bursts' chips at their age `alpha` of the way into the
/// current step, then the sky behind them and the `outline` round the prop
/// in focus, all through `view`; dig arrows on `dig_face`, over the terrain
/// and the stones. With `toon`, inked (`Ink.zig`) where the GPU allows.
/// @returns {usize} how many terrain and prop meshes were drawn.
pub fn draw(view: p.View, sky: Sky, pieces: []const terrain.Piece, material: terrain.Material, stone_pieces: []const props.Piece, other_pieces: []const []const props.Piece, prop_material: props.Material, outline: Outline, world: *ecs.world_t, alpha: f32, dig_face: ?core.dig.Face, toon: bool, ink: *Ink) usize {
    const height = @max(0, view.eye.y);
    const near_plane = @max(near, height * near_per_height);
    const far_plane = far + height;
    const inked = toon and ink.begin();
    prop_material.setFoliageMark(inked);
    const n = draw3D(view, sky, pieces, material, stone_pieces, other_pieces, prop_material, outline, world, alpha, dig_face, near_plane, far_plane, inked, toon);
    if (inked) ink.end(near_plane, far_plane);
    return n;
}

fn draw3D(view: p.View, sky: Sky, pieces: []const terrain.Piece, material: terrain.Material, stone_pieces: []const props.Piece, other_pieces: []const []const props.Piece, prop_material: props.Material, outline: Outline, world: *ecs.world_t, alpha: f32, dig_face: ?core.dig.Face, near_plane: f32, far_plane: f32, inked: bool, toon: bool) usize {
    rl.gl.rlSetClipPlanes(near_plane, far_plane); // read by beginMode3D
    rl.beginMode3D(camera(view));
    // Foliage's alpha 0 is a mark for the ink, not a blend; endMode3D flushes rlgl's batch first.
    if (inked) rl.gl.rlDisableColorBlend();
    defer if (inked) rl.gl.rlEnableColorBlend();
    defer rl.endMode3D();
    const view_proj = glsl.viewProj();
    const frustum = terrain.frustumOf(view_proj);
    var n = terrain.draw(pieces, frustum, view.eye, material, dig_face, toon);
    n += props.draw(stone_pieces, frustum, view.eye, prop_material, dig_face);
    for (other_pieces) |kind| n += props.draw(kind, frustum, view.eye, prop_material, null);
    chips.draw(world, alpha, view.dir);
    sky.draw(view_proj);
    // After the sky: the outline may leave no depth, so the sky would cover it.
    n += outline.draw(view, frustum, prop_material, near_plane, inked);
    return n;
}
