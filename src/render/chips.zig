//! Draws the dig bursts' chips (`game.burst`, `core.DigBurst`): small
//! opaque hexagons facing the camera, in the dug face's colour, through
//! rlgl's immediate mode. They shrink rather than fade, so there's no
//! blending and no depth sorting.
const std = @import("std");
const rl = @import("raylib");
const ecs = @import("zflecs");
const core = @import("core");
const game = @import("game");

const Vec3 = core.Vec3;

comptime {
    // No fog on chips: a burst's rim is within a hex size of a point in the
    // shovel's reach, and no chip flies farther than its top launch speed
    // (the jitter is per axis, so up to √3 of it) and its fall allow, all
    // well short of where the fog begins, even after the player walks away.
    const b = core.DigBurst;
    const t = b.lifetime;
    const speed = b.up_speed + b.out_speed + b.tube_speed + @sqrt(3.0) * b.jitter_speed;
    const flight = speed * t + 0.5 * b.gravity * t * t;
    const most = game.player.Tuning.ranges;
    std.debug.assert(most.reach[1] + core.world.hex_size + most.walk_speed[1] * t + flight < core.sky.fog_start);
}

/// Draws every live burst's chips at their age `alpha` of the way into the
/// current step, seen looking along unit `dir`.
pub fn draw(world: *ecs.world_t, alpha: f32, dir: Vec3) void {
    // The chips' plane: across the view, so each faces the camera.
    const right = dir.cross(Vec3.up).normalize();
    const up = right.cross(dir);
    var corners: [6]Vec3 = undefined; // unit hexagon, counter-clockwise on screen
    for (&corners, 0..) |*c, k| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(k));
        c.* = right.scale(@cos(a)).add(up.scale(@sin(a)));
    }

    rl.gl.rlBegin(rl.gl.rl_triangles);
    defer rl.gl.rlEnd();
    var it = ecs.each(world, game.burst.Burst);
    while (ecs.each_next(&it)) {
        const bursts = ecs.field(&it, game.burst.Burst, 0) orelse continue;
        for (bursts) |b| {
            const age = b.ageAt(alpha);
            if (age >= core.DigBurst.lifetime) continue; // every chip has shrunk away
            const c = rl.getColor(b.shape.color);
            rl.gl.rlColor4ub(c.r, c.g, c.b, 0xFF);
            var chips = b.shape.chips(age);
            while (chips.next()) |chip| {
                var p: [6]Vec3 = undefined;
                for (&p, corners) |*v, corner| v.* = chip.at.add(corner.scale(chip.size));
                // A fan of 4 tris from corner 0.
                for (1..5) |k| {
                    for ([_]Vec3{ p[0], p[k], p[k + 1] }) |v| rl.gl.rlVertex3f(v.x, v.y, v.z);
                }
            }
        }
    }
}
