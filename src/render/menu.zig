//! Draws the pause menu (`core.Menu`) over the dimmed, frozen world: the
//! title, then its items as a stack of bars.
const std = @import("std");
const rl = @import("raylib");
const core = @import("core");
const Fonts = @import("Fonts.zig");
const pixels = @import("pixels.zig");
const Item = core.Menu.Item;

// Alpha of the dark over the world, and of an item's bar over that.
const dim = 0.55;
const bar_alpha = 0.8;
// Fits any label.
const buf_len = 64;

/// What the items that switch something show as their state.
pub const State = struct {
    free_mouse: bool,
    auto_walk: bool,
    /// The outline look's name.
    outline: []const u8,
    full_needles: bool,
    fullscreen: bool,
    info: bool,
    hint: bool,
};

/// @param menu {core.Menu} an open menu.
pub fn draw(menu: core.Menu, state: State, fonts: Fonts) void {
    const dark = rl.getColor(core.palette.background);
    const sand = rl.getColor(core.palette.sand);
    const screen = pixels.screen();
    rl.drawRectangleV(.init(0, 0), .init(screen[0], screen[1]), rl.fade(dark, dim));
    const layout: core.Menu.Layout = .init(screen);

    // As big as fits its rectangle.
    const title = layout.title();
    const full = rl.measureTextEx(fonts.title, Fonts.title_text, title.h, 0);
    drawCentred(fonts.title, Fonts.title_text, title, title.h * @min(1, title.w / full.x), sand);

    for (core.Menu.items) |item| {
        const r = layout.item(item);
        const on = item == menu.selected;
        rl.drawRectangleRec(.{ .x = r.x, .y = r.y, .width = r.w, .height = r.h }, if (on) sand else rl.fade(dark, bar_alpha));
        var buf: [buf_len]u8 = undefined;
        drawCentred(fonts.text, label(&buf, item, state), r, layout.unit, if (on) dark else sand);
    }
}

/// An item's text: its name, its key in brackets, then any state.
fn label(buf: []u8, item: Item, state: State) [:0]const u8 {
    const name, const value: []const u8 = switch (item) {
        .@"resume" => return "Resume (Esc)",
        .end_game => return "End game",
        .back_to_spawn => .{ "Back to spawn", "" },
        .free_mouse => .{ "Free mouse", onOff(state.free_mouse) },
        .auto_walk => .{ "Auto-walk", onOff(state.auto_walk) },
        .outline => .{ "Outline style", state.outline },
        .full_needles => .{ "Full pine needles", onOff(state.full_needles) },
        .fullscreen => .{ "Fullscreen", onOff(state.fullscreen) },
        .info => .{ "GPU/CPU/frames info", onOff(state.info) },
        .hint => .{ "Controls hint", onOff(state.hint) },
    };
    return std.fmt.bufPrintSentinel(buf, "{s} ({c}){s}{s}", .{ name, item.key().?, if (value.len > 0) ": " else "", value }, 0) catch "?";
}

fn onOff(on: bool) []const u8 {
    return if (on) "on" else "off";
}

fn drawCentred(font: rl.Font, text: [:0]const u8, r: core.Menu.Rect, size: f32, color: rl.Color) void {
    const box = rl.measureTextEx(font, text, size, 0);
    rl.drawTextEx(font, text, .init(@round(r.x + (r.w - box.x) / 2), @round(r.y + (r.h - box.y) / 2)), size, 0, color);
}
