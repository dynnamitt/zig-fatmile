//! Screen-space overlay: the top-right FPS + CPU work + chunk/draw readout, and
//! the controls hint.
const std = @import("std");
const rl = @import("raylib");
const core = @import("core");

// Right-aligned, raylib's default font size. The buffer fits any i32 FPS and
// any sane ms pair; a line that doesn't fit shows "?".
const margin = 16;
const font_size = 20;
const line_gap = 4;
const buf_len = 64;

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

/// Bottom-left controls hint, for a `free` mouse or mouse look.
pub fn drawHint(free: bool) void {
    const text = if (free)
        "drag: look  mouse: aim  M: mouse look  WASD: walk  R: auto-walk  F/right-click/RT: dig"
    else
        "mouse: look  M: free mouse  WASD: walk  R: auto-walk  F/right-click/RT: dig";
    rl.drawText(text, margin, rl.getScreenHeight() - margin - font_size, font_size, rl.getColor(core.palette.sand));
}

/// One right-aligned line; `line` 0 is the top.
fn drawLine(text: [:0]const u8, line: i32) void {
    const x = rl.getScreenWidth() - margin - rl.measureText(text, font_size);
    rl.drawText(text, x, margin + line * (font_size + line_gap), font_size, rl.getColor(core.palette.sand));
}
