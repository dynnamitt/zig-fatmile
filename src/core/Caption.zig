//! A line of text shown for a moment, such as what was just picked up. A new
//! one takes the last one's place. Drawing is in `render/hud.zig`.
const std = @import("std");
const Caption = @This();

/// How long it shows, in seconds, the last `fade` of it fading out.
const lifetime: f32 = 1.3;
const fade: f32 = 0.3;
const max_len = 48;

buf: [max_len:0]u8 = @splat(0),
/// Seconds it still shows.
left: f32 = 0,

/// Says that a `name` was picked up.
pub fn pickedUp(c: *Caption, name: []const u8) void {
    c.buf = @splat(0);
    _ = std.fmt.bufPrint(&c.buf, "Picked up {s}", .{name}) catch {}; // cut short
    c.left = lifetime;
}

pub fn advance(c: *Caption, dt: f32) void {
    c.left = @max(0, c.left - dt);
}

pub fn text(c: *const Caption) [:0]const u8 {
    return std.mem.sliceTo(&c.buf, 0);
}

/// How solid it is, `0..1`; 0 once it is gone.
pub fn alpha(c: Caption) f32 {
    return @min(1, c.left / fade);
}

const testing = std.testing;
const rock = @import("rock");

test "it shows for a second, fades and is gone; a new one starts over" {
    var c: Caption = .{};
    try testing.expectEqual(0, c.alpha());
    c.pickedUp("rhodonite");
    c.advance(0.95);
    try testing.expectEqual(1, c.alpha());
    c.advance(0.25);
    try testing.expect(c.alpha() > 0 and c.alpha() < 1);
    c.pickedUp("quartz");
    try testing.expectEqualStrings("Picked up quartz", c.text());
    try testing.expectEqual(1, c.alpha());
    c.advance(9);
    try testing.expectEqual(0, c.alpha());
}

test "every mineral's name fits" {
    for (std.enums.values(rock.minerals.Kind)) |kind| {
        const name = rock.minerals.of(kind).name;
        var c: Caption = .{};
        c.pickedUp(name);
        try testing.expect(std.mem.endsWith(u8, c.text(), name));
    }
}
