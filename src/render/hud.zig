//! Screen-space overlay: the top-right FPS + CPU work + chunk/draw readout, and
//! the controls hint.
const std = @import("std");
const rl = @import("raylib");
const core = @import("core");
const pixels = @import("pixels.zig");

// Sizes in font pixels, times `pixels.scale` on screen, so the text grows
// with the window. font_size is the size raylib's default font is drawn at.
const margin = 8;
const font_size = 10;
const line_gap = 2;
// Fits any i32 FPS and any sane ms pair; a line that doesn't fit shows "?".
const buf_len = 64;
/// Text outline width, in halves of a font pixel, in `palette.background`,
/// so it reads over the sky.
const outline_halves = 1;

/// Draws FPS, `stats` (mean/max CPU ms per frame), the loaded chunk count
/// and how many terrain meshes were drawn after culling (plus "auto-walk" while on, and the debug camera lift while above
/// the eye) in the top-right corner. Not rl.drawFPS: its lime/orange/red
/// colours ignore the theme.
pub fn drawStats(stats: core.FrameStats, chunks: usize, draws: usize, auto_walk: bool, lift: f32) void {
    var buf: [buf_len]u8 = undefined;
    drawLine(std.fmt.bufPrintSentinel(&buf, "{d} FPS", .{rl.getFPS()}, 0) catch "FPS ?", 0);
    drawLine(std.fmt.bufPrintSentinel(&buf, "cpu {d:.2}/{d:.2} ms", .{ stats.mean_ms, stats.max_ms }, 0) catch "cpu ?", 1);
    drawLine(std.fmt.bufPrintSentinel(&buf, "{d} chunks, {d} draws", .{ chunks, draws }, 0) catch "chunks ?", 2);
    if (auto_walk) drawLine("auto-walk", 3);
    if (lift > 0) drawLine(std.fmt.bufPrintSentinel(&buf, "lift {d:.0} m", .{lift}, 0) catch "lift ?", 3 + @as(i32, @intFromBool(auto_walk)));
}

/// Bottom-left controls hint, one control a line, stacked up from the
/// bottom margin.
/// @param {bool} free - a free mouse (drag looks, the shovel follows the
///   mouse), else mouse look
pub fn drawHint(free: bool) void {
    const common = [_][:0]const u8{ "WASD: walk", "R: auto-walk", "F/right-click/RT: dig" };
    const free_lines = [_][:0]const u8{ "drag: look", "mouse: aim", "M: mouse look" } ++ common;
    const look_lines = [_][:0]const u8{ "mouse: look", "M: free mouse" } ++ common;
    const lines: []const [:0]const u8 = if (free) &free_lines else &look_lines;
    const px = pixels.scale();
    const bottom = rl.getScreenHeight() - (margin + font_size) * px;
    for (lines, 0..) |text, i| {
        const up: i32 = @intCast(lines.len - 1 - i);
        drawOutlined(text, margin * px, bottom - up * (font_size + line_gap) * px, px);
    }
}

/// One right-aligned line; `line` 0 is the top.
fn drawLine(text: [:0]const u8, line: i32) void {
    const px = pixels.scale();
    const x = rl.getScreenWidth() - margin * px - rl.measureText(text, font_size * px);
    drawOutlined(text, x, (margin + line * (font_size + line_gap)) * px, px);
}

/// `text` in sand at `x`, `y`, `px` screen pixels per font pixel, outlined:
/// drawn first at every offset round it.
fn drawOutlined(text: [:0]const u8, x: i32, y: i32, px: i32) void {
    const size = font_size * px;
    const outline = @divTrunc(outline_halves * px, 2); // at least 1: px is 2 or more
    const dark = rl.getColor(core.palette.background);
    var dy: i32 = -outline;
    while (dy <= outline) : (dy += outline) {
        var dx: i32 = -outline;
        while (dx <= outline) : (dx += outline)
            if (dx != 0 or dy != 0) rl.drawText(text, x + dx, y + dy, size, dark);
    }
    rl.drawText(text, x, y, size, rl.getColor(core.palette.sand));
}
