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

/// The pointer held last frame and where it was; null while none was.
held: ?struct { by: Pointer, at: [2]f32 } = null,

/// Takes this frame's held pointer (null if none) and its screen position.
/// @returns {[2]f32} the motion in pixels since last frame if the same
///   pointer was held then too, else zero.
pub fn update(d: *Drag, by: ?Pointer, at: [2]f32) [2]f32 {
    const last = d.held;
    d.held = if (by) |p| .{ .by = p, .at = at } else null;
    const p = by orelse return .{ 0, 0 };
    const l = last orelse return .{ 0, 0 };
    if (!std.meta.eql(l.by, p)) return .{ 0, 0 };
    return .{ at[0] - l.at[0], at[1] - l.at[1] };
}

const testing = std.testing;

test "a press never moves; holding on does" {
    var d: Drag = .{};
    try testing.expectEqual([2]f32{ 0, 0 }, d.update(.{ .touch = 3 }, .{ 500, 200 }));
    try testing.expectEqual([2]f32{ 4, -2 }, d.update(.{ .touch = 3 }, .{ 504, 198 }));
    try testing.expectEqual([2]f32{ 0, 0 }, d.update(null, .{ 504, 198 }));
    // A new touch far from where the last one lifted: no jump.
    try testing.expectEqual([2]f32{ 0, 0 }, d.update(.{ .touch = 4 }, .{ 10, 10 }));
    try testing.expectEqual([2]f32{ 1, 1 }, d.update(.{ .touch = 4 }, .{ 11, 11 }));
}

test "a change of pointer starts a new drag" {
    var d: Drag = .{};
    _ = d.update(.{ .touch = 1 }, .{ 0, 0 });
    // The first finger lifted; the second is now touch 0.
    try testing.expectEqual([2]f32{ 0, 0 }, d.update(.{ .touch = 2 }, .{ 300, 0 }));
    try testing.expectEqual([2]f32{ 0, 0 }, d.update(.mouse, .{ 50, 50 }));
    try testing.expectEqual([2]f32{ -5, 0 }, d.update(.mouse, .{ 45, 50 }));
}
