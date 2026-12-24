//! Screen-space overlay: the top-right FPS + CPU work + chunk/draw readout, and
//! the controls hint, in `Fonts.text`.
const std = @import("std");
const rl = @import("raylib");
const core = @import("core");
const pixels = @import("pixels.zig");
const Fonts = @import("Fonts.zig");

// Sizes in font pixels, times `pixels.scale` on screen, so the text grows
// with the window.
const margin = 8;
const font_size = 12;
const line_gap = 1;
// Fits any i32 FPS and any sane ms pair; a line that doesn't fit shows "?".
const buf_len = 64;

/// Draws FPS, `stats` (mean/max CPU ms per frame), the loaded chunk count
/// and how many meshes were drawn after culling, in the top-right corner while
/// `info` is on; under them, always, "auto-walk" while on, and the debug
/// camera lift while above the eye. Not rl.drawFPS: its lime/orange/red
/// colours ignore the theme.
pub fn drawStats(fonts: Fonts, info: bool, stats: core.FrameStats, chunks: usize, draws: usize, auto_walk: bool, lift: f32) void {
    var buf: [buf_len]u8 = undefined;
    var line: i32 = 0;
    if (info) {
        drawLine(fonts, std.fmt.bufPrintSentinel(&buf, "{d} FPS", .{rl.getFPS()}, 0) catch "FPS ?", &line);
        drawLine(fonts, std.fmt.bufPrintSentinel(&buf, "cpu {d:.2}/{d:.2} ms", .{ stats.mean_ms, stats.max_ms }, 0) catch "cpu ?", &line);
        drawLine(fonts, std.fmt.bufPrintSentinel(&buf, "{d} chunks, {d} draws", .{ chunks, draws }, 0) catch "chunks ?", &line);
    }
    if (auto_walk) drawLine(fonts, "auto-walk", &line);
    if (lift > 0) drawLine(fonts, std.fmt.bufPrintSentinel(&buf, "lift {d:.0} m", .{lift}, 0) catch "lift ?", &line);
}

/// Bottom-left controls hint, one control a line, stacked up from the
/// bottom margin.
/// @param {bool} free - a free mouse (drag looks, the shovel follows the
///   mouse), else mouse look
pub fn drawHint(fonts: Fonts, free: bool) void {
    const common = [_][:0]const u8{ "WASD: walk", keyHint(.auto_walk, "auto-walk"), "F/right-click/RT: dig", keyHint(.outline, "outline style"), "Esc/Start: menu" };
    const free_lines = [_][:0]const u8{ "drag: look", "mouse: aim", keyHint(.free_mouse, "mouse look") } ++ common;
    const look_lines = [_][:0]const u8{ "mouse: look", keyHint(.free_mouse, "free mouse") } ++ common;
    const lines: []const [:0]const u8 = if (free) &free_lines else &look_lines;
    const px = pixels.scale();
    const bottom = rl.getScreenHeight() - (margin + font_size) * px;
    for (lines, 0..) |text, i| {
        const up: i32 = @intCast(lines.len - 1 - i);
        drawOutlined(fonts, text, margin * px, bottom - up * (font_size + line_gap) * px, px);
    }
}

/// A menu item's key and what it does.
fn keyHint(comptime item: core.Menu.Item, comptime does: []const u8) [:0]const u8 {
    return std.fmt.comptimePrint("{c}: {s}", .{ comptime item.key().?, does });
}

/// One right-aligned line; `line` 0 is the top, and goes on to the next.
fn drawLine(fonts: Fonts, text: [:0]const u8, line: *i32) void {
    const px = pixels.scale();
    const x = rl.getScreenWidth() - margin * px - @as(i32, @ceil(rl.measureTextEx(fonts.text, text, @floatFromInt(font_size * px), 0).x));
    drawOutlined(fonts, text, x, (margin + line.* * (font_size + line_gap)) * px, px);
    line.* += 1;
}

/// `text` in sand at `x`, `y`, `px` screen pixels per font pixel, outlined:
/// drawn first at every offset round it.
fn drawOutlined(fonts: Fonts, text: [:0]const u8, x: i32, y: i32, px: i32) void {
    const size: f32 = @floatFromInt(font_size * px);
    // Half a font pixel (px is 2 or more), so the text reads over the sky.
    const outline = @divTrunc(px, 2);
    const dark = rl.getColor(core.palette.background);
    var dy: i32 = -outline;
    while (dy <= outline) : (dy += outline) {
        var dx: i32 = -outline;
        while (dx <= outline) : (dx += outline)
            if (dx != 0 or dy != 0) rl.drawTextEx(fonts.text, text, at(x + dx, y + dy), size, 0, dark);
    }
    rl.drawTextEx(fonts.text, text, at(x, y), size, 0, rl.getColor(core.palette.sand));
}

fn at(x: i32, y: i32) rl.Vector2 {
    return .init(@floatFromInt(x), @floatFromInt(y));
}
