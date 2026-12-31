//! Entry point: owns the window and the frame loop, and wires `core`, `game`
//! and the renderer together. Game logic belongs in `game`, drawing in
//! `render/`, platform shims in `platform/`. Native and web run the same
//! code; only the loop driver and the window's starting size below differ.
const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");
const ecs = @import("zflecs");
const core = @import("core");
const game = @import("game");
const config = @import("config");
const desktop = @import("platform/desktop.zig");
const hud = @import("render/hud.zig");
const pixels = @import("render/pixels.zig");
const menu_view = @import("render/menu.zig");
const Fonts = @import("render/Fonts.zig");
const scene = @import("render/scene.zig");
const Sky = @import("render/Sky.zig");
const Shovel = @import("render/Shovel.zig");
const Outline = @import("render/outline.zig").Outline;
const Ink = @import("render/Ink.zig");
const TerrainStream = @import("TerrainStream.zig");

// The size the window is made with. Natively `desktop.fitWindow` then fits
// it to the monitor, and you can drag or maximize it; on web raylib sizes
// the canvas to the browser viewport (window.innerWidth/innerHeight) and
// follows its resizes.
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
/// Gamepad button that digs and picks up, as F and right-click do.
const pad_dig: rl.GamepadButton = .right_trigger_2;
/// Regrows the world round the player by the Explorer's numbers (`regrow`), in
/// `-Dexplorer` builds.
const regrow_key: rl.KeyboardKey = .g;
/// Gamepad button that opens the menu and goes back in it, as Escape does (Start).
const pad_menu: rl.GamepadButton = .middle_right;
/// Gamepad button that goes one step back in the menu (B).
const pad_back: rl.GamepadButton = .right_face_right;
/// Gamepad button that picks the menu's selected item (A).
const pad_pick: rl.GamepadButton = .right_face_down;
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
var outline: Outline = undefined;
var ink: Ink = undefined;
var fonts: Fonts = undefined;
var around: game.player.Surroundings = undefined;
var clock: core.FixedClock = .{};
/// Walk forward without holding anything: R toggles it (web: the page's
/// auto-walk button sends R), so touchscreens can travel.
var auto_walk = false;
/// The pointer held last frame, so only a drag turns the view.
var drag: core.Drag = .{};
/// Whether the shovel follows the mouse or sits at the centre; whether the
/// mouse looks or points.
var aim: core.Aim = .{};
/// The menu: while it is open the world stands still. It is at the start,
/// with the title world behind it.
var menu: core.Menu = .{};
/// Which way the title's view looks (`core.title`), rad.
var title_yaw: f32 = 0;
/// A game starts, or the one going on ends, at the next frame's start:
/// making its world, or the title's, holds up that frame, so this one says so
/// first.
var entering = false;
/// The FPS, CPU and draw count readout is shown.
var show_info = false;
/// The controls hint is shown.
var show_hint = false;
/// The menu's "Quit" was picked: the loop drivers in `main` stop.
var ended = false;
var stats: core.FrameStats = .{};
/// Debug: metres the camera floats above the player's eye. No upper limit.
var lift: f32 = 0;
/// What a dig of the cell under the shovel would do this frame; see
/// `fatmile_can_dig`.
var verdict: core.dig.Verdict = .no_cell;
/// Whether the aim ray meets a stone to pick up; see `fatmile_can_pick_up`.
var can_pick_up = false;
/// What was just picked up.
var caption: core.Caption = .{};
/// Seeds each dig burst's spread.
var burst_seed: std.Random.SplitMix64 = .init(0x5eed_d16);

pub fn main() !void {
    rl.setConfigFlags(.{ .window_resizable = true });
    rl.initWindow(width, height, "zig-fatmile");
    defer rl.closeWindow();
    rl.setExitKey(.null); // Escape opens the menu, which has Quit
    if (builtin.os.tag != .emscripten) desktop.fitWindow(); // on the web the canvas fills the page
    updateCursor();

    sky = try .load();
    defer sky.unload();
    shovel = try .load();
    defer shovel.unload();
    fonts = try .load();
    defer fonts.unload();
    outline = try .load(std.heap.c_allocator);
    defer outline.unload();
    ink = try .load();
    defer ink.unload();
    world = ecs.init();
    defer _ = ecs.fini(world);
    // Before the world ends: it holds the stream's prop entities.
    stream = try .init(std.heap.c_allocator, world, core.world.title_seed);
    defer stream.deinit();
    around = .{ .ground = stream.terrain.asGround(), .blockers = &stream.blockers, .brush = &stream.brush };
    game.register(world, &around);
    if (game.explorer.enabled) TerrainStream.showHabits(world); // only the Explorer reads them
    game.explorer.start(world); // -Dexplorer, native only
    if (config.threads > 0) ecs.set_threads(world, config.threads); // -Dthreads, native only

    player = game.player.spawn(world, loadSpawn() orelse return error.NoGroundAtSpawn, 0);

    if (builtin.os.tag == .emscripten) {
        // raylib's web pacing (WindowShouldClose's emscripten_sleep, SetTargetFPS's
        // WaitTime) isn't vsync-aligned and needs Asyncify. Never returns, so
        // the defers above don't run.
        std.os.emscripten.emscripten_set_main_loop(webFrame, web_loop_fps, web_simulate_infinite_loop);
    } else {
        rl.setTargetFPS(60);
        while (!ended and !rl.windowShouldClose()) frame();
    }
}

/// Loads everything round the spawn point at once, so the player starts on
/// the ground.
/// @returns {?core.Vec3} the spawn point (`core.ground.spawnPoint`) on the
///   ground as it is now; null if its chunk didn't load.
fn loadSpawn() ?core.Vec3 {
    stream.update(0, 0, .all);
    return core.ground.spawnPoint(stream.terrain.asGround(), &stream.blockers);
}

/// Puts the player down at the spawn point, standing still. Without ground
/// there they stay where they are.
/// @returns {bool} whether there was ground.
fn respawn() bool {
    auto_walk = false;
    lift = 0;
    const at = loadSpawn() orelse {
        std.log.err("no ground at the spawn point", .{});
        return false;
    };
    game.player.place(world, player, at, 0);
    return true;
}

/// Leaves the world as it is, digs and all, for a fresh one: the entered
/// seed's to play in, or the title's, with the menu over it.
fn enter(playing: bool) void {
    game.burst.clear(world);
    game.focus.set(world, null);
    caption = .{};
    clock = .{};
    title_yaw = 0;
    stream.reset(if (playing) menu.number.value() else core.world.title_seed, game.params.snapshot(world));
    if (respawn()) menu.enter(playing) else if (playing) {
        return enter(false); // the title's world did load once, so this ends there
    }
    updateCursor();
}

/// Regrows everything loaded by the numbers as they are now in the Explorer
/// (`game.params`). The player stays where they are, and what they dug and picked
/// up stays so. Holds up the frame, like `enter`.
fn regrow() void {
    game.focus.set(world, null); // on a prop that goes
    stream.regrow(game.params.snapshot(world));
    loadRound();
}

/// Switches the toon look (`TerrainStream.setToon`) and builds everything
/// round the player again. Holds up the frame, like `regrow`.
fn toggleToon() void {
    game.focus.set(world, null); // on a prop that goes
    stream.setToon(!stream.toon);
    loadRound();
}

/// Loads everything round the player at once.
fn loadRound() void {
    const at = ecs.get(world, player, game.player.Position).?.at;
    stream.update(at.x, at.z, .all);
}

/// The web's loop driver. There is no window to close, so quitting
/// stops the loop, and the page says so (`fatmile_ended`).
fn webFrame() callconv(.c) void {
    if (ended) return std.os.emscripten.emscripten_cancel_main_loop();
    frame();
}

fn frame() void {
    const work_start = rl.getTime();
    if (entering) {
        entering = false;
        enter(!menu.playing);
    }
    if (rl.isKeyPressed(.escape) or rl.isGamepadButtonPressed(0, pad_menu) or
        (menu.open and rl.isGamepadButtonPressed(0, pad_back))) menuBack();
    for (std.enums.values(core.Menu.Item)) |item| if (item.key()) |key| {
        if (rl.isKeyPressed(@fromBackingInt(key))) pick(item);
    };
    if (game.explorer.enabled and rl.isKeyPressed(regrow_key)) regrow();
    // With the menu open the world stands still: no input, no steps, no aim.
    const shovel_at: ?rl.Vector2 = if (menu.open) null else step();
    if (shovel_at == null) {
        menuInput();
        game.explorer.answer(world);
    }
    const view = if (menu.playing) playerView() else titleView();
    const target: TerrainStream.Target = if (shovel_at) |p| aimAt(view, p) else .nothing;
    const cell = if (target == .cell) target.cell else null;
    verdict = if (cell) |c| stream.canDig(c) else .no_cell;
    // Between steps, never during one: systems read the terrain. The dig
    // goes first, so `update`'s refresh covers the chunks it rebuilds.
    if (cell) |c| if (actionPressed()) {
        const old_rim = stream.dig(c) catch blk: {
            std.log.err("out of memory: couldn't dig cell {d},{d}", .{ c.q, c.r });
            break :blk null;
        };
        // The old top bursts out as the cell drops; a new seed per dig.
        if (old_rim) |rim| {
            _ = game.burst.spawn(world, .init(rim, stream.style().faceColor(c, rim[0].y), burst_seed.next()));
            verdict = stream.canDig(c); // the shovel and dig button show the dug cell's new state
        }
    };
    can_pick_up = stream.canPickUp(target);
    if (can_pick_up and actionPressed()) {
        const stone = stream.pickUp(target.prop) catch blk: {
            std.log.err("out of memory: couldn't pick up the stone", .{});
            break :blk null;
        };
        if (stone) |st| {
            caption.pickedUp(core.minerals.of(st.form.mineral).name);
            can_pick_up = false;
        }
    }
    const at = ecs.get(world, player, game.player.Position).?.at;
    stream.update(at.x, at.z, .{});
    outline.update(world, stream.style());
    outline.color = if (stream.toon) core.palette.focus_outline_toon else core.palette.focus_outline;

    rl.beginDrawing();
    defer rl.endDrawing();
    rl.clearBackground(rl.getColor(core.palette.background)); // the sky covers it
    // The dig arrows: on the cell's face, towards its targets, while it can be dug.
    const dig_face = switch (verdict) {
        .can_dig => |d| core.dig.face(&stream.terrain, cell.?, d.toward),
        else => null,
    };
    const draws = scene.draw(view, sky, stream.loaded.items(.piece), stream.material, stream.loaded.items(.stones), &stream.plainPieces(), stream.prop_material, outline, world, clock.alpha(), dig_face, stream.toon, &ink);

    // CPU work = ECS steps + chunk loads + issuing draw calls, up to here.
    // Flush raylib's last draw batch first so it counts. GPU time isn't
    // measured (GL runs asynchronously, so it shows up at present); the
    // present (buffer swap, vsync and setTargetFPS waits) is idle time and
    // stays out. On web performance.now() is coarsened (~0.1 ms), so read
    // the mean, not one frame.
    rl.gl.rlDrawRenderBatchActive();
    stats.add(rl.getFrameTime(), @floatCast(rl.getTime() - work_start));
    hud.drawStats(fonts, show_info, stats, stream.loaded.len, draws, stream.biomes().at(.fromWorld(at.x, at.z, core.world.hex_size)), auto_walk, lift);
    if (show_hint) hud.drawHint(fonts, aim.free);
    if (!menu.open) hud.drawCaption(fonts, caption);
    if (shovel_at) |p| shovel.draw(p, target == .prop, verdict) else if (entering) menu_view.drawLoading(fonts) else menu_view.draw(menu, .{
        .free_mouse = aim.free,
        .outline = @tagName(outline.look),
        .full_needles = stream.full_needles,
        .toon = stream.toon,
        .fullscreen = rl.isWindowState(.{ .borderless_windowed_mode = true }),
        .info = show_info,
        .hint = show_hint,
    }, fonts);
}

/// The player's view, raised by the debug lift.
fn playerView() game.player.View {
    var view = game.player.view(world, player, clock.alpha());
    view.eye.y += lift;
    return view;
}

/// The view behind the title, turned on by this frame (`core.title`).
fn titleView() game.player.View {
    title_yaw = core.title.turn(title_yaw, rl.getFrameTime());
    const at = ecs.get(world, player, game.player.Position).?.at;
    return .{ .eye = at.add(.{ .x = 0, .y = core.title.eye_height, .z = 0 }), .dir = core.title.dir(title_yaw) };
}

/// Takes the player's input and runs the world's steps for this frame.
/// @returns {rl.Vector2} where the shovel's blade tip goes. It follows the
///   last input (`core.Aim`): after the mouse (free) it digs the cell under
///   the mouse, else the cell the view looks at, from the screen centre.
fn step() rl.Vector2 {
    const shovel_at = vec2(readInput(ecs.get_mut(world, player, game.player.Intent).?));
    // Fixed steps, never raylib's raw dt: one long frame would otherwise
    // apply a huge step, and dt=0 (first frame) makes flecs measure its own clock.
    for (0..clock.advance(rl.getFrameTime())) |_| _ = ecs.progress(world, core.FixedClock.step_dt);
    caption.advance(rl.getFrameTime());
    lift = @max(0, lift + axis(.e, .q) * (lift_base_rate + lift_gain * lift) * rl.getFrameTime());
    return shovel_at;
}

/// What the view ray through `at` on screen meets, within reach of the camera
/// (the debug lift can put everything out of reach). A stone or shroom it
/// meets first takes the focus, and the ray then aims at no cell: only bare
/// ground can be dug.
fn aimAt(view: game.player.View, at: rl.Vector2) TerrainStream.Target {
    const ray = scene.viewThrough(view, at);
    const target = stream.targetAlong(ray.eye, ray.dir, game.player.tuning(world).reach);
    game.focus.set(world, if (target == .prop) target.prop else null);
    return target;
}

/// Opens the menu, or goes one step back in it, which at its root closes it.
fn menuBack() void {
    const was_open = menu.open;
    menu.back();
    if (menu.open != was_open) updateCursor();
}

/// Does what a menu item does, picked in the menu or by its key.
fn pick(item: core.Menu.Item) void {
    switch (item) {
        .start, .end_game => entering = true,
        .@"resume" => menuBack(),
        .quit => ended = true,
        .display, .seed, .sound, .controls, .back => menu.show(item.page().?),
        .digits => menu.editing = !menu.editing,
        .random_seed => menu.number.set(@intCast(rl.getRandomValue(0, core.world.seed_count - 1))),
        .default_seed => menu.number.set(core.world.default_seed),
        .free_mouse => {
            aim.free = !aim.free;
            updateCursor();
        },
        .outline => outline.look = outline.look.next(),
        .full_needles => stream.setFullNeedles(!stream.full_needles),
        .toon => toggleToon(),
        .fullscreen => {
            // On the web the page makes itself fullscreen, buttons and all,
            // where raylib would only take the canvas (web/shell.html).
            rl.toggleBorderlessWindowed();
        },
        .info => show_info = !show_info,
        .hint => show_hint = !show_hint,
        .back_to_spawn => {
            if (!menu.playing) return; // the title has no player
            menu.open = false;
            updateCursor();
            // What was dug stays dug. If it fails, the next `update` loads
            // the ground here again.
            _ = respawn();
        },
    }
}

/// The open menu's own input. Arrows, WASD or the D-pad select and Enter,
/// Space or A pick; the mouse selects by moving over an item and picks by a
/// click, which a tap also is on the web. Picking the seed's digits turns up
/// and down to changing one and left and right to moving between them, until
/// they are picked again. Left, right and the number keys do that at once,
/// and a click on a digit's upper or lower half steps it.
fn menuInput() void {
    const right = pressed(&.{ .right, .d }, .left_face_right) - pressed(&.{ .left, .a }, .left_face_left);
    if (right != 0) menu.right(right);
    for (0..10) |n| {
        const digit: c_int = @intCast(n);
        if (rl.isKeyPressed(@fromBackingInt(@backingInt(rl.KeyboardKey.zero) + digit)) or
            rl.isKeyPressed(@fromBackingInt(@backingInt(rl.KeyboardKey.kp_0) + digit))) menu.typeDigit(@intCast(n));
    }
    const down = pressed(&.{ .down, .s }, .left_face_down) - pressed(&.{ .up, .w }, .left_face_up);
    if (down != 0) menu.down(down);
    if (pressed(&.{ .enter, .kp_enter, .space }, pad_pick) != 0) return pick(menu.selected);
    _ = updateAim(); // for `mouse_own`: the cursor's jump as the menu opens isn't a move
    const click = rl.isMouseButtonPressed(.left);
    const delta = rl.getMouseDelta();
    const moved = aim.mouse_own and (delta.x != 0 or delta.y != 0);
    if (!click and !moved) return; // a resting mouse leaves the keys' selection
    const layout: core.Menu.Layout = .init(menu, pixels.screen());
    const hit = layout.at(xy(rl.getMousePosition())) orelse return;
    if (!click) return menu.select(hit.item);
    if (menu.click(hit)) |item| pick(item);
}

/// 1 if one of `keys` or gamepad 0's `button` went down this frame, else 0.
fn pressed(keys: []const rl.KeyboardKey, button: rl.GamepadButton) i32 {
    for (keys) |k| if (rl.isKeyPressed(k)) return 1;
    return @intFromBool(rl.isGamepadButtonPressed(0, button));
}

/// Sets the cursor for the mouse's job: seen over the menu, hidden with a
/// free mouse (the shovel is the pointer), else locked. Call it when that
/// changes. The aim starts over, as the cursor's lock and release move it.
fn updateCursor() void {
    aim.recentre();
    drag = .{};
    if (menu.open or aim.free) {
        rl.enableCursor();
        if (menu.open) rl.showCursor() else rl.hideCursor();
    } else {
        rl.showCursor(); // seen while unlocked (web), to click with
        rl.disableCursor();
    }
}

/// Whether the menu is open, for the web page to hide its buttons.
export fn fatmile_menu_open() bool {
    return menu.open;
}

/// Whether the mouse looks, with the cursor locked. The web page reads it
/// when the browser drops that lock, which is all that Escape then does: it
/// presses Escape for the game, so the menu opens.
export fn fatmile_mouse_locked() bool {
    return !menu.open and !aim.free;
}

/// Whether auto-walk is on, for the web page's button.
export fn fatmile_auto_walk() bool {
    return auto_walk;
}

/// Whether the game was quit from the menu, for the web page to say so.
export fn fatmile_ended() bool {
    return ended;
}

/// Whether `actionPressed` would dig now. The web page (web/shell.html)
/// reads it every animation frame and shows its dig button while it holds;
/// the button then presses F, the game's own input. Natively nothing calls
/// it, but it's the same code.
export fn fatmile_can_dig() bool {
    return verdict == .can_dig;
}

/// Whether `actionPressed` would pick up a stone now: the page's dig button
/// then says so, and presses F as well.
export fn fatmile_can_pick_up() bool {
    return can_pick_up;
}

/// F, right-click or the gamepad's dig button, pressed this frame: digs the
/// cell under the shovel, or picks up the stone in focus, which hides any cell.
fn actionPressed() bool {
    return rl.isKeyPressed(.f) or rl.isMouseButtonPressed(.right) or
        rl.isGamepadButtonPressed(0, pad_dig); // false with no gamepad
}

/// Mouse, touch, keyboard and gamepad 0 → the player's intent, and the
/// shovel's place on screen (`core.Aim`). Touch looks by dragging a finger.
/// The mouse looks by moving, its cursor locked (the default), or, with a
/// free mouse (M), by dragging with the left button. Pressing alone never
/// turns the view (`core.Drag`): on the web a touch is also a left press,
/// with the mouse position jumped to the finger, so that jump never counts
/// as mouse look either (`Aim.mouse_own`).
/// @returns {[2]f32} where the shovel's blade tip goes, px.
fn readInput(intent: *game.player.Intent) [2]f32 {
    // Finger 0 by its id (a lifted first finger hands index 0 to the next);
    // natively there are no touches. Else a free mouse, while its left
    // button is held.
    const d = drag.update(if (rl.getTouchPointCount() > 0)
        .{ .by = .{ .touch = rl.getTouchPointId(0) }, .at = xy(rl.getTouchPosition(0)) }
    else if (aim.free and rl.isMouseButtonDown(.left))
        .{ .by = .mouse, .at = xy(rl.getMousePosition()) }
    else
        null);
    const shovel_at = updateAim();
    const m: [2]f32 = if (!aim.free and aim.mouse_own) xy(rl.getMouseDelta()) else .{ 0, 0 };
    intent.look_delta[0] -= (d[0] + m[0]) * mouse_sensitivity;
    intent.look_delta[1] -= (d[1] + m[1]) * mouse_sensitivity;

    // After the delta is read: locking moves the cursor.
    if (!aim.free and aim.mouse_own and rl.isMouseButtonPressed(.left)) {
        // The browser locks the cursor only after a click or key, and not at
        // once after Escape (the mouse then turns the view unlocked); a
        // click takes it. Natively it is still held.
        rl.disableCursor();
        aim.last_mouse = null; // the cursor jumps to the centre
    }

    var walk: [2]f32 = .{ axis(.d, .a), axis(.w, .s) };
    var turn: [2]f32 = .{ axis(.left, .right), axis(.up, .down) };
    if (rl.isGamepadAvailable(0)) {
        walk[0] += stick(.left_x);
        walk[1] -= stick(.left_y); // stick up is negative
        turn[0] -= stick(.right_x);
        turn[1] -= stick(.right_y);
    }
    if (rl.isKeyPressed(.r)) auto_walk = !auto_walk;
    if (auto_walk) walk[1] += 1; // capped to full speed in core.motion
    intent.walk = walk;
    intent.look_rate = .{ turn[0] * turn_rate, turn[1] * turn_rate };
    return shovel_at;
}

/// Gives `aim` this frame's input.
/// @returns {[2]f32} where the shovel's blade tip goes, px.
fn updateAim() [2]f32 {
    return aim.update(.{
        .screen = pixels.screen(),
        .mouse = xy(rl.getMousePosition()),
        .touched = rl.getTouchPointCount() > 0,
        .touch_id = rl.getTouchPointId(0),
        .dragging = drag.held != null,
        .sticks = sticks(),
        .pad_button = padPressed(),
        .dt = rl.getFrameTime(),
    });
}

/// Gamepad 0's sticks (left x, y, right x, y), zero inside the deadzone or
/// with no gamepad.
fn sticks() [4]f32 {
    if (!rl.isGamepadAvailable(0)) return @splat(0);
    return .{ stick(.left_x), stick(.left_y), stick(.right_x), stick(.right_y) };
}

/// Any button of gamepad 0 went down this frame. False with no gamepad.
fn padPressed() bool {
    if (!rl.isGamepadAvailable(0)) return false;
    for (@backingInt(rl.GamepadButton.left_face_up)..@backingInt(rl.GamepadButton.right_thumb) + 1) |b|
        if (rl.isGamepadButtonPressed(0, @fromBackingInt(@intCast(b)))) return true;
    return false;
}

fn vec2(v: [2]f32) rl.Vector2 {
    return .init(v[0], v[1]);
}

fn xy(v: rl.Vector2) [2]f32 {
    return .{ v.x, v.y };
}

/// 1 while `pos` is held, -1 while `neg` is, 0 for both or neither.
fn axis(pos: rl.KeyboardKey, neg: rl.KeyboardKey) f32 {
    return @as(f32, @floatFromInt(@intFromBool(rl.isKeyDown(pos)))) - @as(f32, @floatFromInt(@intFromBool(rl.isKeyDown(neg))));
}

fn stick(a: rl.GamepadAxis) f32 {
    const v = rl.getGamepadAxisMovement(0, a);
    return if (@abs(v) < stick_deadzone) 0 else v;
}
