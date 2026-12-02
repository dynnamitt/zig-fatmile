//! Entry point: owns the window and the frame loop, and wires `core`, `game`
//! and the renderer together. Game logic belongs in `game`, drawing in
//! `render/`, platform shims in `platform/`. Native and web run the same
//! code; only the loop driver below differs.
const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");
const ecs = @import("zflecs");
const core = @import("core");
const game = @import("game");
const config = @import("config");
const hud = @import("render/hud.zig");
const scene = @import("render/scene.zig");
const Sky = @import("render/Sky.zig");
const Shovel = @import("render/Shovel.zig");
const TerrainStream = @import("TerrainStream.zig");

// Starting size. The window is resizable on both platforms: natively you
// drag or maximize it; on web raylib sizes the canvas to the browser
// viewport (window.innerWidth/innerHeight) and follows its resizes.
const width = 800;
const height = 450;
// emscripten_set_main_loop args: fps 0 = requestAnimationFrame; nonzero
// simulate_infinite_loop = never return from main.
const web_loop_fps = 0;
const web_simulate_infinite_loop = 1;

// Input tuning.
const mouse_sensitivity = 0.0025; // rad per pixel
const turn_rate = 2.2; // rad/s, arrows and right stick at full tilt
const stick_deadzone = 0.15;
/// Gamepad button that digs, as F and right-click do.
const pad_dig: rl.GamepadButton = .right_trigger_2;
// Debug camera lift (E up, Q down, never below the eye): climb speed in m/s
// is lift_base_rate + lift_gain × the current lift, so it speeds up with height.
const lift_base_rate = 20;
const lift_gain = 0.5;

/// Root `os` override, so std.heap.page_allocator works on emscripten.
pub const os = if (builtin.os.tag == .emscripten) @import("platform/emscripten.zig").os else struct {};

/// Globals, not locals in main: on web, emscripten_set_main_loop unwinds
/// main's stack and calls frame() later.
var world: *ecs.world_t = undefined;
var player: ecs.entity_t = undefined;
var stream: TerrainStream = undefined;
var sky: Sky = undefined;
var shovel: Shovel = undefined;
var ground: core.ground.Ground = undefined;
var clock: core.FixedClock = .{};
/// Walk forward without holding anything: R toggles it (web: the page's
/// auto-walk button sends R), so touchscreens can travel.
var auto_walk = false;
/// The pointer held last frame, so only a drag turns the view.
var drag: core.Drag = .{};
var stats: core.FrameStats = .{};
/// Debug: metres the camera floats above the player's eye. No upper limit.
var lift: f32 = 0;
/// A diggable cell is under the shovel this frame; see `fatmile_can_dig`.
var can_dig = false;
/// Seeds each dig burst's spread.
var burst_seed: std.Random.SplitMix64 = .init(0x5eed_d16);

pub fn main() !void {
    rl.setConfigFlags(.{ .window_resizable = true });
    rl.initWindow(width, height, "zig-fatmile");
    defer rl.closeWindow();

    sky = try .load();
    defer sky.unload();
    shovel = try .load();
    defer shovel.unload();
    world = ecs.init();
    defer _ = ecs.fini(world);
    // Before the world ends: it holds the stream's stone entities.
    stream = try .init(std.heap.c_allocator, world);
    defer stream.deinit();
    ground = stream.terrain.asGround();
    game.register(world, &ground);
    if (config.threads > 0) ecs.set_threads(world, config.threads); // -Dthreads, native only

    // Everything round the spawn point loads before the first frame, so the
    // player starts on the ground.
    stream.update(0, 0, std.math.maxInt(usize), std.math.maxInt(usize));
    const spawn_y = stream.terrain.heightAt(0, 0) orelse return error.NoGroundAtSpawn;
    player = game.player.spawn(world, .{ .x = 0, .y = spawn_y, .z = 0 }, 0);

    if (builtin.os.tag == .emscripten) {
        // raylib's web pacing (WindowShouldClose's emscripten_sleep, SetTargetFPS's
        // WaitTime) isn't vsync-aligned and needs Asyncify. Never returns, so
        // the defers above don't run.
        std.os.emscripten.emscripten_set_main_loop(frame, web_loop_fps, web_simulate_infinite_loop);
    } else {
        rl.setTargetFPS(60);
        while (!rl.windowShouldClose()) frame();
    }
}

fn frame() callconv(.c) void {
    const work_start = rl.getTime();
    readInput(ecs.get_mut(world, player, game.player.Intent).?);
    // Fixed steps, never raylib's raw dt: one long frame would otherwise
    // apply a huge step, and dt=0 (first frame) makes flecs measure its own clock.
    for (0..clock.advance(rl.getFrameTime())) |_| _ = ecs.progress(world, core.FixedClock.step_dt);
    lift = @max(0, lift + axis(.e, .q) * (lift_base_rate + lift_gain * lift) * rl.getFrameTime());
    var view = game.player.view(world, player, clock.alpha());
    view.eye.y += lift;
    const cam = scene.camera(view);
    const cell = cellAhead(view);
    can_dig = if (cell) |c| stream.canDig(c) else false;
    // Between steps, never during one: systems read the terrain. The dig
    // goes first, so `update`'s refresh covers the chunks it rebuilds.
    if (cell) |c| if (digPressed()) {
        const old_rim = stream.dig(c) catch blk: {
            std.log.err("out of memory: couldn't dig cell {d},{d}", .{ c.q, c.r });
            break :blk null;
        };
        // The old top bursts out as the cell drops; a new seed per dig.
        if (old_rim) |rim| _ = game.burst.spawn(world, .init(rim, TerrainStream.style.flatColor(rim[0].y), burst_seed.next()));
    };
    const at = ecs.get(world, player, game.player.Position).?.at;
    stream.update(at.x, at.z, TerrainStream.loads_per_frame, TerrainStream.stone_loads_per_frame);

    rl.beginDrawing();
    defer rl.endDrawing();
    rl.clearBackground(rl.getColor(core.palette.background)); // the sky covers it
    const draws = scene.draw(cam, sky, stream.loaded.items(.piece), stream.material, stream.loaded.items(.stones), stream.stone_material, world, clock.alpha());

    // CPU work = ECS steps + chunk loads + issuing draw calls, up to here.
    // Flush raylib's last draw batch first so it counts. GPU time isn't
    // measured (GL runs asynchronously, so it shows up at present); the
    // present (buffer swap, vsync and setTargetFPS waits) is idle time and
    // stays out. On web performance.now() is coarsened (~0.1 ms), so read
    // the mean, not one frame.
    rl.gl.rlDrawRenderBatchActive();
    stats.add(rl.getFrameTime(), @floatCast(rl.getTime() - work_start));
    hud.drawStats(stats, stream.loaded.len, draws, auto_walk, lift);
    hud.drawHint();
    shovel.draw(cell != null);
}

/// Whether F (or right-click) would dig now. The web page (web/shell.html)
/// reads it every animation frame and shows its dig button while it holds;
/// the button then presses F, the game's own input. Natively nothing calls
/// it, but it's the same code.
export fn fatmile_can_dig() bool {
    return can_dig;
}

/// The cell whose face is at the screen centre, where the shovel is, within
/// its reach (`game.player.reach` from the camera, so the debug lift can put
/// every cell out of reach), or null. The aim is the view, for every input:
/// no pointer, so touch, mouse and gamepad all dig what they look at.
fn cellAhead(view: game.player.View) ?core.Hex {
    const hit = stream.terrain.raycast(view.eye, view.dir, game.player.reach) orelse return null;
    return stream.terrain.faceAt(hit.x, hit.z);
}

/// F, right-click or the gamepad's dig button, pressed this frame.
fn digPressed() bool {
    return rl.isKeyPressed(.f) or rl.isMouseButtonPressed(.right) or
        (rl.isGamepadAvailable(0) and rl.isGamepadButtonPressed(0, pad_dig));
}

/// Mouse, touch, keyboard and gamepad 0 → the player's intent. Mouse and
/// touch look by dragging (left button held, or a finger), with no pointer
/// lock: raylib's web backend can't report lock state, and a lock the
/// browser drops on Escape would leave the view spinning with a free mouse.
/// Pressing alone never turns the view (`core.Drag`): on the web a touch is
/// also a left press, with the mouse position jumped to the finger.
fn readInput(intent: *game.player.Intent) void {
    if (rl.isKeyPressed(.r)) auto_walk = !auto_walk;

    // Finger 0 by its id (a lifted first finger hands index 0 to the next);
    // natively there are no touches. Else the mouse, while its left button
    // is held.
    const held: ?core.Drag.Pointer, const at = if (rl.getTouchPointCount() > 0)
        .{ .{ .touch = rl.getTouchPointId(0) }, rl.getTouchPosition(0) }
    else if (rl.isMouseButtonDown(.left))
        .{ .mouse, rl.getMousePosition() }
    else
        .{ null, rl.getMousePosition() };
    const d = drag.update(held, .{ at.x, at.y });
    intent.look_delta[0] -= d[0] * mouse_sensitivity;
    intent.look_delta[1] -= d[1] * mouse_sensitivity;

    var walk: [2]f32 = .{ axis(.d, .a), axis(.w, .s) };
    var turn: [2]f32 = .{ axis(.left, .right), axis(.up, .down) };
    if (rl.isGamepadAvailable(0)) {
        walk[0] += stick(.left_x);
        walk[1] -= stick(.left_y); // stick up is negative
        turn[0] -= stick(.right_x);
        turn[1] -= stick(.right_y);
    }
    if (auto_walk) walk[1] += 1; // capped to full speed in core.motion
    intent.walk = walk;
    intent.look_rate = .{ turn[0] * turn_rate, turn[1] * turn_rate };
}

/// 1 while `pos` is held, -1 while `neg` is, 0 for both or neither.
fn axis(pos: rl.KeyboardKey, neg: rl.KeyboardKey) f32 {
    return @as(f32, @floatFromInt(@intFromBool(rl.isKeyDown(pos)))) - @as(f32, @floatFromInt(@intFromBool(rl.isKeyDown(neg))));
}

fn stick(a: rl.GamepadAxis) f32 {
    const v = rl.getGamepadAxisMovement(0, a);
    return if (@abs(v) < stick_deadzone) 0 else v;
}
