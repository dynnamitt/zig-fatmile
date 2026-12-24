//! Where the shovel aims. By default (`free` off) always the screen centre,
//! aiming along the view: the mouse turns the view instead (mouse look). With
//! `free` on, it follows the last input used: the mouse moving
//! frees the shovel to the mouse position, where the dig hits the cell
//! under it; a touch or the gamepad (a stick crossing its deadzone, a
//! button) puts it back at the screen centre, aiming along the view. The
//! keyboard never changes it, so WASD + mouse stays with the mouse, and
//! neither does a click alone: after the gamepad the hidden mouse may rest
//! anywhere, and a right-click there must dig the cell the shovel shows.
//!
//! On the web a touch also moves the mouse position to the finger (and makes
//! a left press), so mouse motion only counts while there were no touches
//! this frame and last: the frame a finger lifts, the touch count is already
//! zero but the position still jumped with it. A tap that lands and lifts
//! between two frames leaves no count at all, only a new touch id, so a
//! change of id counts as a touch too (a mouse never sets one).
//!
//! While the view is dragged, the shovel stays where the drag began: the
//! drag already turns the view under it, and the cursor (not locked) would
//! carry it off the screen.
const std = @import("std");
const Aim = @This();

pub const Mode = enum {
    /// Along the view, from the screen centre.
    centre,
    /// Through the mouse position.
    mouse,
};

/// How long mouse motion is ignored after `recentre` or a change of screen
/// size, s: both make the cursor jump, and a browser takes a while to lock it.
const settle_time = 0.2;

/// One frame's input, as far as the aim cares.
pub const Input = struct {
    /// Screen size, px.
    screen: [2]f32,
    /// Mouse position, px.
    mouse: [2]f32,
    /// Any finger is on the screen.
    touched: bool = false,
    /// Id of the first touch, as last reported (it stays after the lift).
    touch_id: i32 = 0,
    /// The view is being dragged.
    dragging: bool = false,
    /// Gamepad sticks, zero inside their deadzone.
    sticks: [4]f32 = @splat(0),
    /// A gamepad button went down this frame.
    pad_button: bool = false,
    /// The frame's length, s.
    dt: f32 = 0,
};

/// Whether the mouse moving frees the shovel; off, it stays at the centre.
free: bool = false,
mode: Mode = .centre,
/// This frame's mouse motion is the mouse's own: no touch this frame or
/// last moved its position, there was a last frame to move from, and the
/// cursor isn't settling.
mouse_own: bool = false,
/// Where the shovel is drawn in `.mouse` mode, px.
pointer: [2]f32 = .{ 0, 0 },
/// Last frame's mouse position; null before the first frame.
last_mouse: ?[2]f32 = null,
/// Mouse motion is ignored for this long yet, s (`settle_time`).
settle: f32 = 0,
/// Last frame's screen size; null before the first frame.
last_screen: ?[2]f32 = null,
/// Last frame's touch id; null before the first frame.
last_touch_id: ?i32 = null,
/// A finger was on the screen last frame.
touched_last: bool = false,
/// Which sticks were past their deadzone last frame.
sticks_last: [4]bool = @splat(false),

/// Takes this frame's input.
/// @returns {[2]f32} where the shovel's blade tip goes on screen, px: the
///   mouse (held still while dragging) in `.mouse` mode, else the centre.
pub fn update(a: *Aim, in: Input) [2]f32 {
    if (a.last_screen) |s| if (!std.meta.eql(s, in.screen)) {
        a.settle = settle_time;
    };
    a.last_screen = in.screen;
    const last = if (a.settle > 0) null else a.last_mouse;
    a.settle = @max(0, a.settle - in.dt);
    const touched = in.touched or
        (if (a.last_touch_id) |id| id != in.touch_id else false);
    const touched_last = a.touched_last;
    // A stick counts as used when it crosses its deadzone, not while it
    // rests past it: a drifting stick mustn't hold the shovel at the centre.
    var stick_moved = false;
    for (in.sticks, &a.sticks_last) |v, *was| {
        const past = v != 0;
        if (past and !was.*) stick_moved = true;
        was.* = past;
    }
    a.last_mouse = in.mouse;
    a.last_touch_id = in.touch_id;
    a.touched_last = touched;
    a.mouse_own = last != null and !touched and !touched_last;

    if (touched or stick_moved or in.pad_button) {
        a.mode = .centre;
    } else if (a.free and !touched_last and a.mode == .centre) {
        if (last) |l| if (!std.meta.eql(l, in.mouse)) {
            a.mode = .mouse;
            // A drag that frees the shovel holds it where the mouse was.
            a.pointer = onScreen(l, in.screen);
        };
    }
    if (a.mode == .centre) return .{ @floor(in.screen[0] / 2), @floor(in.screen[1] / 2) };
    if (!in.dragging) a.pointer = onScreen(in.mouse, in.screen);
    return a.pointer;
}

/// Back at the centre, ignoring the mouse until it has settled: call it when
/// the cursor is locked or released, or `free` changes. That moves the mouse,
/// which mustn't free the shovel or turn the view.
pub fn recentre(a: *Aim) void {
    a.mode = .centre;
    a.settle = settle_time;
}

fn onScreen(at: [2]f32, screen_size: [2]f32) [2]f32 {
    return .{ std.math.clamp(at[0], 0, screen_size[0]), std.math.clamp(at[1], 0, screen_size[1]) };
}

const testing = std.testing;
const screen: [2]f32 = .{ 800, 450 };
const centre: [2]f32 = .{ 400, 225 };

test "starts at the centre; the mouse moving frees it" {
    var a: Aim = .{ .free = true };
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 10, 10 } }));
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 10, 10 } }));
    try testing.expectEqual([2]f32{ 12, 10 }, a.update(.{ .screen = screen, .mouse = .{ 12, 10 } }));
    // Keeps it while the mouse rests (keyboard only).
    try testing.expectEqual(Mode.mouse, a.mode);
    try testing.expectEqual([2]f32{ 12, 10 }, a.update(.{ .screen = screen, .mouse = .{ 12, 10 } }));
}

test "a click alone keeps the centre" {
    var a: Aim = .{ .free = true };
    _ = a.update(.{ .screen = screen, .mouse = .{ 10, 10 } });
    _ = a.update(.{ .screen = screen, .mouse = .{ 10, 10 } });
    try testing.expectEqual(Mode.centre, a.mode);
}

test "the gamepad takes it back to the centre" {
    var a: Aim = .{ .free = true };
    _ = a.update(.{ .screen = screen, .mouse = .{ 0, 0 } });
    _ = a.update(.{ .screen = screen, .mouse = .{ 5, 0 } });
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 5, 0 }, .pad_button = true }));
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 5, 0 } }));
    // Both in one frame: the gamepad wins.
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 9, 0 }, .sticks = .{ 0, 0, 0.5, 0 } }));
}

test "a stick resting past its deadzone doesn't hold the centre" {
    var a: Aim = .{ .free = true };
    const drift: [4]f32 = .{ 0, 0, 0.2, 0 };
    _ = a.update(.{ .screen = screen, .mouse = .{ 0, 0 }, .sticks = drift });
    try testing.expectEqual(Mode.centre, a.mode);
    try testing.expectEqual([2]f32{ 5, 0 }, a.update(.{ .screen = screen, .mouse = .{ 5, 0 }, .sticks = drift }));
    // Let go and pushed again: the gamepad is back.
    _ = a.update(.{ .screen = screen, .mouse = .{ 5, 0 } });
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 5, 0 }, .sticks = drift }));
}

test "a touch, and the mouse jump as it lands and lifts, keep the centre" {
    var a: Aim = .{ .free = true };
    _ = a.update(.{ .screen = screen, .mouse = .{ 0, 0 } });
    _ = a.update(.{ .screen = screen, .mouse = .{ 3, 0 } });
    // The finger lands: the mouse position jumps to it.
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 400, 300 }, .touched = true, .touch_id = 1 }));
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 410, 300 }, .touched = true, .touch_id = 1 }));
    // It lifts: no touches, but the position still moved with it.
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 420, 300 }, .touch_id = 1 }));
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 420, 300 }, .touch_id = 1 }));
    // A real mouse afterwards.
    try testing.expectEqual([2]f32{ 421, 300 }, a.update(.{ .screen = screen, .mouse = .{ 421, 300 }, .touch_id = 1 }));
}

test "a tap between two frames shows only as a new touch id" {
    var a: Aim = .{ .free = true };
    _ = a.update(.{ .screen = screen, .mouse = .{ 0, 0 } });
    _ = a.update(.{ .screen = screen, .mouse = .{ 3, 0 } });
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 500, 100 }, .touch_id = 7 }));
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 500, 100 }, .touch_id = 7 }));
}

test "a drag holds the shovel; it stays on the screen" {
    var a: Aim = .{ .free = true };
    _ = a.update(.{ .screen = screen, .mouse = .{ 0, 0 } });
    _ = a.update(.{ .screen = screen, .mouse = .{ 100, 100 } });
    try testing.expectEqual([2]f32{ 100, 100 }, a.update(.{ .screen = screen, .mouse = .{ 300, 100 }, .dragging = true }));
    try testing.expectEqual([2]f32{ 800, 100 }, a.update(.{ .screen = screen, .mouse = .{ 900, 100 } }));
}

test "a drag from the centre frees the shovel where it began" {
    var a: Aim = .{ .free = true };
    _ = a.update(.{ .screen = screen, .mouse = .{ 100, 100 } });
    try testing.expectEqual([2]f32{ 100, 100 }, a.update(.{ .screen = screen, .mouse = .{ 150, 100 }, .dragging = true }));
}

test "not free: the mouse never moves it; a touch's jump isn't the mouse's own" {
    var a: Aim = .{};
    _ = a.update(.{ .screen = screen, .mouse = .{ 0, 0 } });
    try testing.expect(!a.mouse_own); // no last frame
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 50, 0 } }));
    try testing.expect(a.mouse_own);
    _ = a.update(.{ .screen = screen, .mouse = .{ 400, 300 }, .touched = true, .touch_id = 1 });
    try testing.expect(!a.mouse_own);
    _ = a.update(.{ .screen = screen, .mouse = .{ 420, 300 }, .touch_id = 1 }); // the lift
    try testing.expect(!a.mouse_own);
    _ = a.update(.{ .screen = screen, .mouse = .{ 421, 300 }, .touch_id = 1 });
    try testing.expect(a.mouse_own);
}

test "recentre goes back to the centre and ignores the cursor's jump, also a late one" {
    var a: Aim = .{ .free = true };
    _ = a.update(.{ .screen = screen, .mouse = .{ 0, 0 } });
    _ = a.update(.{ .screen = screen, .mouse = .{ 5, 0 } });
    a.recentre();
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 90, 90 }, .dt = settle_time / 2.0 }));
    try testing.expectEqual(centre, a.update(.{ .screen = screen, .mouse = .{ 400, 225 }, .dt = settle_time / 2.0 }));
    try testing.expect(!a.mouse_own);
    try testing.expectEqual([2]f32{ 401, 225 }, a.update(.{ .screen = screen, .mouse = .{ 401, 225 } }));
    try testing.expect(a.mouse_own);
}

test "a new screen size makes the mouse settle" {
    var a: Aim = .{};
    _ = a.update(.{ .screen = .{ 640, 400 }, .mouse = .{ 0, 0 } });
    _ = a.update(.{ .screen = screen, .mouse = .{ 50, 0 }, .dt = settle_time });
    try testing.expect(!a.mouse_own);
    _ = a.update(.{ .screen = screen, .mouse = .{ 50, 0 } });
    try testing.expect(a.mouse_own);
}
