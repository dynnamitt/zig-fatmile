//! Look by dragging: turns the position of whatever pointer is held into
//! screen motion, so only a drag moves the view. The frame a pointer goes
//! down (a mouse button pressed, a finger landing) gives no motion, however
//! far its position jumped, and so does a change of pointer: on the web a
//! touch moves the mouse position to the finger, and when the first of two
//! fingers lifts, the other one takes its place.
const std = @import("std");
const Drag = @This();

/// What is held: the mouse, or one finger by its touch id.
pub const Pointer = union(enum) { mouse, touch: i32 };

/// A held pointer and its screen position, px.
pub const Held = struct { by: Pointer, at: [2]f32 };

/// The pointer held last frame; null while none was.
held: ?Held = null,

/// Takes this frame's held pointer, null if none.
/// @returns {[2]f32} its motion in pixels since last frame if the same
///   pointer was held then too, else zero.
pub fn update(d: *Drag, now: ?Held) [2]f32 {
    const last = d.held;
    d.held = now;
    const n = now orelse return .{ 0, 0 };
    const l = last orelse return .{ 0, 0 };
    if (!std.meta.eql(l.by, n.by)) return .{ 0, 0 };
    return .{ n.at[0] - l.at[0], n.at[1] - l.at[1] };
}

const testing = std.testing;

test "a press never moves; holding on does" {
    var d: Drag = .{};
    try testing.expectEqual([2]f32{ 0, 0 }, d.update(.{ .by = .{ .touch = 3 }, .at = .{ 500, 200 } }));
    try testing.expectEqual([2]f32{ 4, -2 }, d.update(.{ .by = .{ .touch = 3 }, .at = .{ 504, 198 } }));
    try testing.expectEqual([2]f32{ 0, 0 }, d.update(null));
    // A new touch far from where the last one lifted: no jump.
    try testing.expectEqual([2]f32{ 0, 0 }, d.update(.{ .by = .{ .touch = 4 }, .at = .{ 10, 10 } }));
    try testing.expectEqual([2]f32{ 1, 1 }, d.update(.{ .by = .{ .touch = 4 }, .at = .{ 11, 11 } }));
}

test "a change of pointer starts a new drag" {
    var d: Drag = .{};
    _ = d.update(.{ .by = .{ .touch = 1 }, .at = .{ 0, 0 } });
    // The first finger lifted; the second is now touch 0.
    try testing.expectEqual([2]f32{ 0, 0 }, d.update(.{ .by = .{ .touch = 2 }, .at = .{ 300, 0 } }));
    try testing.expectEqual([2]f32{ 0, 0 }, d.update(.{ .by = .mouse, .at = .{ 50, 50 } }));
    try testing.expectEqual([2]f32{ -5, 0 }, d.update(.{ .by = .mouse, .at = .{ 45, 50 } }));
}
