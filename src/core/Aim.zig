//! Where the shovel aims: it follows the last input used. A real mouse
//! (moved or clicked) frees the shovel to the mouse position, where the dig
//! hits the cell under it; a touch or the gamepad (a stick past its deadzone,
//! a button) puts it back at the screen centre, aiming along the view. The
//! keyboard never changes it, so WASD + mouse stays with the mouse.
//!
//! On the web a touch also moves the mouse position to the finger (and makes
//! a left press), so mouse input only counts while there were no touches
//! this frame and last: the frame a finger lifts, the touch count is already
//! zero but the position still jumped with it.
const std = @import("std");
const Aim = @This();

pub const Mode = enum {
    /// Along the view, from the screen centre.
    centre,
    /// Through the mouse position.
    mouse,
};

/// One frame's input, as far as the aim cares.
pub const Input = struct {
    /// Mouse position, px.
    mouse: [2]f32,
    /// A mouse button went down this frame.
    clicked: bool = false,
    /// Any finger is on the screen.
    touched: bool = false,
    /// A gamepad stick is past its deadzone or a button went down.
    pad: bool = false,
};

mode: Mode = .centre,
/// Last frame's mouse position; null before the first frame.
last_mouse: ?[2]f32 = null,
/// A finger was on the screen last frame.
touched_last: bool = false,

/// Takes this frame's input.
/// @returns {Mode} where the shovel aims this frame.
pub fn update(a: *Aim, in: Input) Mode {
    const last = a.last_mouse;
    const touched_last = a.touched_last;
    a.last_mouse = in.mouse;
    a.touched_last = in.touched;
    if (in.touched or in.pad) {
        a.mode = .centre;
    } else if (!touched_last) {
        const moved = if (last) |l| !std.meta.eql(l, in.mouse) else false;
        if (moved or in.clicked) a.mode = .mouse;
    }
    return a.mode;
}

const testing = std.testing;

test "starts at the centre; the mouse moving frees it" {
    var a: Aim = .{};
    try testing.expectEqual(Mode.centre, a.update(.{ .mouse = .{ 10, 10 } }));
    try testing.expectEqual(Mode.centre, a.update(.{ .mouse = .{ 10, 10 } }));
    try testing.expectEqual(Mode.mouse, a.update(.{ .mouse = .{ 12, 10 } }));
    // Keeps it while the mouse rests (keyboard only).
    try testing.expectEqual(Mode.mouse, a.update(.{ .mouse = .{ 12, 10 } }));
}

test "a click counts as the mouse" {
    var a: Aim = .{};
    _ = a.update(.{ .mouse = .{ 10, 10 } });
    try testing.expectEqual(Mode.mouse, a.update(.{ .mouse = .{ 10, 10 }, .clicked = true }));
}

test "the gamepad takes it back to the centre" {
    var a: Aim = .{};
    _ = a.update(.{ .mouse = .{ 0, 0 } });
    _ = a.update(.{ .mouse = .{ 5, 0 } });
    try testing.expectEqual(Mode.centre, a.update(.{ .mouse = .{ 5, 0 }, .pad = true }));
    try testing.expectEqual(Mode.centre, a.update(.{ .mouse = .{ 5, 0 } }));
    // Both in one frame: the gamepad wins.
    try testing.expectEqual(Mode.centre, a.update(.{ .mouse = .{ 9, 0 }, .pad = true }));
}

test "a touch, and the mouse jump as it lands and lifts, keep the centre" {
    var a: Aim = .{};
    _ = a.update(.{ .mouse = .{ 0, 0 } });
    _ = a.update(.{ .mouse = .{ 3, 0 } });
    // The finger lands: the mouse position jumps to it, with a left press.
    try testing.expectEqual(Mode.centre, a.update(.{ .mouse = .{ 400, 300 }, .clicked = true, .touched = true }));
    try testing.expectEqual(Mode.centre, a.update(.{ .mouse = .{ 410, 300 }, .touched = true }));
    // It lifts: no touches, but the position still moved with it.
    try testing.expectEqual(Mode.centre, a.update(.{ .mouse = .{ 420, 300 } }));
    try testing.expectEqual(Mode.centre, a.update(.{ .mouse = .{ 420, 300 } }));
    // A real mouse afterwards.
    try testing.expectEqual(Mode.mouse, a.update(.{ .mouse = .{ 421, 300 } }));
}
