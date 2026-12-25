//! Draws the menu (`core.Menu`) over the dimmed world: the title, then the
//! open page: its name, its items as a stack of bars, and its text.
const std = @import("std");
const rl = @import("raylib");
const core = @import("core");
const Fonts = @import("Fonts.zig");
const pixels = @import("pixels.zig");
const Menu = core.Menu;
const Item = Menu.Item;

// Alpha of the dark over the world, and of an item's bar over that.
const dim = 0.55;
const bar_alpha = 0.8;
// Fits any label.
const buf_len = 64;
// Text size of a line that isn't an item, and of a digit of the seed, in
// text sizes of an item.
const line_size = 0.85;
const digit_size = 1.5;
// Left edges of the controls list's columns, as fractions of its width.
const columns = [_]f32{ 0.02, 0.4, 0.74 };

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
pub fn draw(menu: Menu, state: State, fonts: Fonts) void {
    const layout = drawTitle(menu, fonts);
    const dark = rl.getColor(core.palette.background);
    const sand = rl.getColor(core.palette.sand);
    drawCentred(fonts.text, heading(menu.page), layout.heading(), layout.unit, sand);

    for (menu.items(), 0..) |item, n| {
        const r = layout.item(n);
        const on = item == menu.selected;
        rl.drawRectangleRec(rectangle(r), if (on) sand else rl.fade(dark, bar_alpha));
        const color = if (on) dark else sand;
        if (item == .digits) {
            drawDigits(menu, layout, r, fonts, color);
            continue;
        }
        var buf: [buf_len]u8 = undefined;
        drawCentred(fonts.text, label(&buf, menu, item, state), r, layout.unit, color);
    }

    if (menu.lines() > 0) {
        const first = layout.line(0);
        const last = layout.line(menu.lines() - 1);
        rl.drawRectangleRec(.{ .x = first.x, .y = first.y, .width = first.w, .height = last.y + last.h - first.y }, rl.fade(dark, bar_alpha));
    }
    for (0..menu.lines()) |n| {
        const r = layout.line(n);
        const size = layout.unit * line_size;
        if (menu.page == .controls) {
            for (Menu.controls[n], columns) |text, x| drawAt(fonts.text, text, r.x + r.w * x, r, size, if (n == 0) rl.fade(sand, 0.6) else sand);
            continue;
        }
        var buf: [buf_len]u8 = undefined;
        drawCentred(fonts.text, line(&buf, menu, n), r, size, sand);
    }
}

/// Instead of the menu, while a world is about to be made.
pub fn drawLoading(fonts: Fonts) void {
    const layout = drawTitle(.{}, fonts);
    drawCentred(fonts.text, "Making the world...", layout.heading(), layout.unit, rl.getColor(core.palette.sand));
}

/// Dims the screen and draws the title.
fn drawTitle(menu: Menu, fonts: Fonts) Menu.Layout {
    const screen = pixels.screen();
    rl.drawRectangleV(.init(0, 0), .init(screen[0], screen[1]), rl.fade(rl.getColor(core.palette.background), dim));
    const layout: Menu.Layout = .init(menu, screen);
    // As big as fits its rectangle.
    const title = layout.title();
    const full = rl.measureTextEx(fonts.title, Fonts.title_text, title.h, 0);
    drawCentred(fonts.title, Fonts.title_text, title, title.h * @min(1, title.w / full.x), rl.getColor(core.palette.sand));
    return layout;
}

/// The seed's digits in the item's rectangle `row`, each between an arrow up
/// and one down, with a frame round the one being edited.
fn drawDigits(menu: Menu, layout: Menu.Layout, row: Menu.Rect, fonts: Fonts, color: rl.Color) void {
    for (menu.number.digits, 0..) |d, n| {
        const r = layout.digit(row, n);
        const text = [_:0]u8{d};
        drawCentred(fonts.text, &text, r, layout.unit * digit_size, color);
        const x = r.x + r.w / 2;
        const half = layout.unit * 0.35;
        const top = r.y + layout.unit * 0.35;
        const bottom = r.y + r.h - layout.unit * 0.35;
        // Counter-clockwise on screen, as raylib wants them.
        rl.drawTriangle(.init(x, top), .init(x - half, top + half), .init(x + half, top + half), color);
        rl.drawTriangle(.init(x, bottom), .init(x + half, bottom - half), .init(x - half, bottom - half), color);
        if (menu.editing and n == menu.number.cursor)
            rl.drawRectangleLinesEx(rectangle(r), @max(1, @round(layout.unit * 0.12)), color);
    }
}

/// A page's name; the root has none.
fn heading(page: Menu.Page) [:0]const u8 {
    return switch (page) {
        .root => "",
        .display => "Display",
        .seed => "Seed",
        .sound => "Sound",
        .controls => "Controls",
    };
}

/// The `n`th line of the page's text, but for the controls list.
fn line(buf: []u8, menu: Menu, n: usize) [:0]const u8 {
    return switch (menu.page) {
        .seed => if (n == 0) print(buf, "This world is {s}", .{&menu.number.digits}) else "End the game to change it",
        .sound => "No sounds yet",
        .root, .display, .controls => "",
    };
}

/// An item's text: its name, then any key in brackets and any state.
fn label(buf: []u8, menu: Menu, item: Item, state: State) [:0]const u8 {
    const name, const value: []const u8 = switch (item) {
        .play => return if (menu.playing) "Resume (Esc)" else "Start",
        .leave => return if (menu.playing) "End game" else "Quit",
        .display => return "Display",
        .seed => return print(buf, "Seed: {s}", .{&menu.number.digits}),
        .sound => return "Sound",
        .controls => return "Controls",
        .random_seed => return "Random",
        .default_seed => return "Default",
        .back => return "Back",
        .digits => return "",
        .back_to_spawn => .{ "Back to spawn", "" },
        .free_mouse => .{ "Free mouse", onOff(state.free_mouse) },
        .auto_walk => .{ "Auto-walk", onOff(state.auto_walk) },
        .outline => .{ "Outline style", state.outline },
        .full_needles => .{ "Full pine needles", onOff(state.full_needles) },
        .fullscreen => .{ "Fullscreen", onOff(state.fullscreen) },
        .info => .{ "GPU/CPU/frames info", onOff(state.info) },
        .hint => .{ "Controls hint", onOff(state.hint) },
    };
    return print(buf, "{s} ({c}){s}{s}", .{ name, item.key().?, if (value.len > 0) ": " else "", value });
}

fn print(buf: []u8, comptime fmt: []const u8, args: anytype) [:0]const u8 {
    return std.fmt.bufPrintSentinel(buf, fmt, args, 0) catch "?";
}

fn onOff(on: bool) []const u8 {
    return if (on) "on" else "off";
}

fn rectangle(r: Menu.Rect) rl.Rectangle {
    return .{ .x = r.x, .y = r.y, .width = r.w, .height = r.h };
}

fn drawCentred(font: rl.Font, text: [:0]const u8, r: Menu.Rect, size: f32, color: rl.Color) void {
    drawAt(font, text, r.x + (r.w - rl.measureTextEx(font, text, size, 0).x) / 2, r, size, color);
}

/// `text` from `x` on, halfway down `r`.
fn drawAt(font: rl.Font, text: [:0]const u8, x: f32, r: Menu.Rect, size: f32, color: rl.Color) void {
    const h = rl.measureTextEx(font, text, size, 0).y;
    rl.drawTextEx(font, text, .init(@round(x), @round(r.y + (r.h - h) / 2)), size, 0, color);
}
