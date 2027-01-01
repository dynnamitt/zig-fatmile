//! The menu's state: whether it is open (the game is then paused), whether
//! a game is going on behind it or the title world, its page, the item
//! selected, the seed being entered, and where each thing lies on screen.
//! Drawing is in `render/menu.zig`; what an item does is in `main.zig`.
const std = @import("std");
const SeedEntry = @import("SeedEntry.zig");
const Menu = @This();

pub const Page = enum {
    root,
    display,
    seed,
    sound,
    controls,
};

/// Everything a page can list; `items` says which and in what order.
pub const Item = enum {
    start,
    @"resume",
    back_to_spawn,
    display,
    seed,
    sound,
    controls,
    /// Back to the title.
    end_game,
    quit,

    fullscreen,
    outline,
    full_needles,
    toon,

    digits,
    random_seed,
    default_seed,

    free_mouse,
    hint,
    info,

    /// To the root page.
    back,

    /// The key that does the same without the menu, as its upper-case
    /// letter (also raylib's key code). Resume's Escape is no letter.
    pub fn key(i: Item) ?u8 {
        return switch (i) {
            .back_to_spawn => 'B',
            .fullscreen => 'L',
            .outline => 'O',
            .full_needles => 'N',
            .toon => 'T',
            .info => 'I',
            .free_mouse => 'M',
            .hint => 'H',
            else => null,
        };
    }

    /// The page it opens, if that's what it does.
    pub fn page(i: Item) ?Page {
        return switch (i) {
            .display => .display,
            .seed => .seed,
            .sound => .sound,
            .controls => .controls,
            .back => .root,
            else => null,
        };
    }
};

/// The controls listed on the Controls page: what for, keyboard and mouse,
/// gamepad. The first line heads the columns. The toggles above the list
/// name their own keys.
pub const controls = [_][3][:0]const u8{
    .{ "", "Keys, mouse", "Gamepad" },
    .{ "Walk", "WASD", "Left stick" },
    .{ "Look", "Mouse, arrows", "Right stick" },
    .{ "Auto-walk", "R", "" },
    .{ "Dig, pick up", "F, right-click", "RT" },
    .{ "Menu, back", "Esc", "Start, B" },
    .{ "Pick", "Arrows, Enter", "D-pad, A" },
    .{ "Camera up, down", "E, Q", "" },
};

/// The game starts paused, at the title.
open: bool = true,
/// A game is going on, else the title world lies behind the menu.
playing: bool = false,
page: Page = .root,
selected: Item = .start,
/// Up, down, left and right change the seed, not the selection. Only while
/// the digits are selected.
editing: bool = false,
/// The world the next game is played in.
number: SeedEntry = .{},

/// The page's items, top to bottom.
pub fn items(m: Menu) []const Item {
    return switch (m.page) {
        .root => if (m.playing)
            &.{ .@"resume", .back_to_spawn, .display, .seed, .sound, .controls, .end_game }
        else
            &.{ .start, .display, .seed, .sound, .controls, .quit },
        .display => &.{ .fullscreen, .outline, .full_needles, .toon, .back },
        // The number is fixed once its world is being played.
        .seed => if (m.playing) &.{.back} else &.{ .digits, .random_seed, .default_seed, .back },
        .sound => &.{.back},
        .controls => &.{ .free_mouse, .hint, .info, .back },
    };
}

/// How many lines of plain text the page has, above its last item.
pub fn lines(m: Menu) usize {
    return switch (m.page) {
        .root, .display => 0,
        .seed => if (m.playing) 2 else 0,
        .sound => 1,
        .controls => controls.len,
    };
}

/// The `n`th of those lines, but for the Controls page, which lists `controls`.
/// @param buf {*[max_line]u8} may hold the text.
pub fn line(m: *const Menu, n: usize, buf: *[max_line]u8) []const u8 {
    return switch (m.page) {
        .root, .display, .controls => unreachable,
        .seed => switch (n) {
            0 => std.fmt.bufPrint(buf, "This world is {s}", .{&m.number.digits}) catch unreachable,
            1 => "End the game to change it",
            else => unreachable,
        },
        .sound => "No sounds yet",
    };
}
pub const max_line = 32;

/// Starts or ends a game: closes the menu, or opens it at the title.
pub fn enter(m: *Menu, playing: bool) void {
    m.* = .{ .open = !playing, .playing = playing, .number = m.number };
    m.selected = m.items()[0];
}

/// Shows `page` with its first item selected; the root with the item that
/// opened the page it comes from.
pub fn show(m: *Menu, page: Page) void {
    const from = m.page;
    m.page = page;
    m.editing = false;
    m.selected = m.items()[0];
    if (page == .root) for (m.items()) |i| if (i.page() == from) {
        m.selected = i;
    };
}

/// Escape: opens the menu, or goes one step back: out of the digits, to the
/// root, to the game. At the title's root it does nothing.
pub fn back(m: *Menu) void {
    if (!m.open) {
        m.enter(true); // a closed menu means a game
        m.open = true;
    } else if (m.editing) {
        m.editing = false;
    } else if (m.page != .root) {
        m.show(.root);
    } else if (m.playing) {
        m.open = false;
    }
}

/// Down by `by` (negative: up): changes the digit at the cursor while
/// editing, else moves the selection, wrapping round.
pub fn down(m: *Menu, by: i32) void {
    if (m.editing) return m.number.step(-by);
    const all = m.items();
    const now: i32 = @intCast(std.mem.findScalar(Item, all, m.selected) orelse 0);
    m.selected = all[@intCast(@mod(now + by, @as(i32, @intCast(all.len))))];
}

/// Right by `by` (negative: left): moves the cursor over the selected digits.
/// The first time it only shows it.
pub fn right(m: *Menu, by: i32) void {
    if (m.selected != .digits) return;
    if (m.editing) m.number.move(by);
    m.editing = true;
}

/// Types `digit` (`0..9`) into the seed, if the page has it.
pub fn typeDigit(m: *Menu, digit: u8) void {
    if (std.mem.findScalar(Item, m.items(), .digits) == null) return;
    m.selected = .digits;
    m.editing = true;
    m.number.put(digit);
}

/// Selects what was clicked, and changes a digit.
/// @returns {?Item} the item to pick; null for the digits.
pub fn click(m: *Menu, hit: Layout.Hit) ?Item {
    m.select(hit.item);
    if (hit.item != .digits) return hit.item;
    if (hit.digit) |d| {
        m.editing = true;
        m.number.cursor = d.n;
        m.number.step(d.by);
    }
    return null;
}

/// Selects `item` of this page; any other than the digits ends their editing.
pub fn select(m: *Menu, item: Item) void {
    m.selected = item;
    if (item != .digits) m.editing = false;
}

/// A rectangle on screen, px.
pub const Rect = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,

    fn contains(r: Rect, at: [2]f32) bool {
        return at[0] >= r.x and at[0] < r.x + r.w and at[1] >= r.y and at[1] < r.y + r.h;
    }
};

/// The title, the page's heading, its items and its text, stacked and centred
/// on the screen. Every page has the same scale and the title in the same place.
pub const Layout = struct {
    // In units: one unit is an item's text size.
    const width = 17;
    const title_height = 3;
    const heading_height = 1.75;
    const item_height = 1.5;
    const digits_height = 3.5;
    const line_height = 1.1;
    const gap = 0.25;
    // The tallest page's.
    const height: f32 = blk: {
        var most: f32 = 0;
        for (every_page) |m| {
            const last = m.items().len - 1;
            most = @max(most, itemTop(m, last) + heightOf(m.items()[last]));
        }
        break :blk most;
    };
    // Kept free round it, in units.
    const margin = 0.5;
    // Width of a digit's box.
    const digit_width = 2;

    menu: Menu,
    /// Text size of an item, px.
    unit: f32,
    /// Top left corner, px.
    x: f32,
    y: f32,

    /// @param screen {[2]f32} the window's size, px.
    pub fn init(menu: Menu, screen: [2]f32) Layout {
        const unit = @max(1, @floor(@min(screen[0] / (width + 2 * margin), screen[1] / (height + 2 * margin))));
        return .{
            .menu = menu,
            .unit = unit,
            .x = @floor((screen[0] - width * unit) / 2),
            .y = @floor((screen[1] - height * unit) / 2),
        };
    }

    /// The full-width strip from `top` down, both in units.
    fn strip(l: Layout, top: f32, h: f32) Rect {
        return .{ .x = l.x, .y = l.y + top * l.unit, .w = width * l.unit, .h = h * l.unit };
    }

    pub fn title(l: Layout) Rect {
        return l.strip(0, title_height);
    }

    /// Where the page's name goes.
    pub fn heading(l: Layout) Rect {
        return l.strip(title_height, heading_height);
    }

    /// The page's `n`th item.
    pub fn item(l: Layout, n: usize) Rect {
        return l.strip(itemTop(l.menu, n), heightOf(l.menu.items()[n]));
    }

    /// Where the page's `n`th item starts, in units: the last one under the text.
    fn itemTop(m: Menu, n: usize) f32 {
        const under_text = n == m.items().len - 1 and m.lines() > 0;
        return stackTop(m, n) + if (under_text) textHeight(m) + gap else 0;
    }

    /// Where the page's first `n` items end, a gap further, in units.
    fn stackTop(m: Menu, n: usize) f32 {
        var top: f32 = title_height + heading_height;
        for (m.items()[0..n]) |i| top += heightOf(i) + gap;
        return top;
    }

    fn textHeight(m: Menu) f32 {
        return @as(f32, @floatFromInt(m.lines())) * line_height;
    }

    fn heightOf(i: Item) f32 {
        return if (i == .digits) digits_height else item_height;
    }

    /// The page's text, all of its lines; empty if it has none.
    pub fn text(l: Layout) Rect {
        return l.strip(stackTop(l.menu, l.menu.items().len - 1), textHeight(l.menu));
    }

    /// The page's `n`th line of text.
    pub fn textLine(l: Layout, n: usize) Rect {
        const h = line_height * l.unit;
        const all = l.text();
        return .{ .x = all.x, .y = all.y + @as(f32, @floatFromInt(n)) * h, .w = all.w, .h = h };
    }

    /// The box of the `n`th digit within the digits' item, `row`.
    pub fn digit(l: Layout, row: Rect, n: usize) Rect {
        const w = digit_width * l.unit;
        const i: f32 = @floatFromInt(n);
        return .{ .x = row.x + (row.w - SeedEntry.len * w) / 2 + i * w, .y = row.y, .w = w, .h = row.h };
    }

    /// What lies at a point on screen, null between and outside the items.
    pub fn at(l: Layout, p: [2]f32) ?Hit {
        for (l.menu.items(), 0..) |i, n| {
            const r = l.item(n);
            if (!r.contains(p)) continue;
            if (i == .digits) for (0..SeedEntry.len) |d| {
                if (l.digit(r, d).contains(p)) return .{ .item = i, .digit = .{ .n = d, .by = if (p[1] < r.y + r.h / 2) 1 else -1 } };
            };
            return .{ .item = i };
        }
        return null;
    }

    pub const Hit = struct {
        item: Item,
        /// The digit there, and what a click adds to it: 1 on its upper
        /// half, else -1.
        digit: ?struct { n: usize, by: i32 } = null,
    };
};

/// Every page, at the title and in a game, its first item selected.
const every_page = blk: {
    const pages = std.enums.values(Page);
    var out: [2 * pages.len]Menu = undefined;
    for (&out, 0..) |*m, i| {
        m.* = .{ .page = pages[i / 2], .playing = i % 2 == 1 };
        m.selected = m.items()[0];
    }
    break :blk out;
};

const testing = std.testing;

test "the game starts paused at the title, with Start selected" {
    const m: Menu = .{};
    try testing.expect(m.open and !m.playing);
    try testing.expectEqual(Item.start, m.items()[0]);
    try testing.expectEqual(Item.start, m.selected);
}

test "back: out of the digits, to the root, then the game; never past the title" {
    var m: Menu = .{};
    m.show(.seed);
    try testing.expectEqual(Item.digits, m.selected);
    m.editing = true;
    m.back();
    try testing.expect(!m.editing and m.page == .seed);
    m.back();
    try testing.expectEqual(Page.root, m.page);
    try testing.expectEqual(Item.seed, m.selected); // where it came from
    m.back();
    try testing.expect(m.open);

    m.enter(true);
    try testing.expect(!m.open);
    m.back();
    try testing.expect(m.open and m.page == .root and m.selected == .@"resume");
    m.back();
    try testing.expect(!m.open);
}

test "a new game keeps the number; in it the number is fixed" {
    var m: Menu = .{};
    m.number.set(123_456);
    m.show(.seed);
    m.enter(true);
    try testing.expectEqual(123_456, m.number.value());
    m.back();
    m.show(.seed);
    m.typeDigit(9);
    m.right(1);
    try testing.expect(!m.editing);
    try testing.expectEqual(123_456, m.number.value());
    m.enter(false);
    try testing.expect(m.open and !m.playing);
    try testing.expectEqual(123_456, m.number.value());
}

test "moving goes through every item of a page and wraps" {
    for (every_page) |start| {
        var m = start;
        for (m.items()) |i| {
            try testing.expectEqual(i, m.selected);
            m.down(1);
        }
        try testing.expectEqual(m.items()[0], m.selected);
        m.down(-1);
        try testing.expectEqual(m.items()[m.items().len - 1], m.selected);
    }
}

test "every item is on some page, and none of a page's keys clash" {
    for (std.enums.values(Item)) |i| {
        const found = for (every_page) |m| {
            if (std.mem.findScalar(Item, m.items(), i) != null) break true;
        } else false;
        try testing.expect(found);
        for (std.enums.values(Item)) |o| {
            if (i != o and i.key() != null) try testing.expect(i.key() != o.key());
        }
    }
}

test "every page stays on the screen, and a point finds its item" {
    for (every_page) |m| for ([_][2]f32{ .{ 800, 450 }, .{ 390, 844 }, .{ 844, 390 }, .{ 2560, 1440 } }) |screen| {
        const l: Layout = .init(m, screen);
        try testing.expect(l.title().x >= 0 and l.title().y >= 0);
        var under = l.heading().y + l.heading().h;
        for (m.items(), 0..) |i, n| {
            const r = l.item(n);
            if (n == m.items().len - 1) for (0..m.lines()) |k| {
                try testing.expect(l.textLine(k).y >= under - 0.1);
                under = l.textLine(k).y + l.textLine(k).h;
            };
            try testing.expect(r.y >= under - 0.1);
            under = r.y + r.h;
            try testing.expectEqual(i, l.at(.{ r.x + r.w / 2, r.y + r.h / 2 }).?.item);
            try testing.expectEqual(null, l.at(.{ r.x + r.w / 2, r.y + r.h + 1 }));
        }
        try testing.expect(under <= screen[1]);
        try testing.expectEqual(null, l.at(.{ l.title().x + 1, l.title().y + 1 }));
    };
}

test "a digit's upper half adds one, its lower half takes one off" {
    var m: Menu = .{};
    m.show(.seed);
    const l: Layout = .init(m, .{ 800, 450 });
    const r = l.digit(l.item(0), 4);
    const up = l.at(.{ r.x + 1, r.y + 1 }).?.digit.?;
    try testing.expectEqual(4, up.n);
    try testing.expectEqual(1, up.by);
    try testing.expectEqual(-1, l.at(.{ r.x + 1, r.y + r.h - 1 }).?.digit.?.by);
    try testing.expectEqual(null, l.at(.{ l.item(0).x + 1, r.y + 1 }).?.digit);
}

test "the digits: right shows the cursor, then moves it; up and down step" {
    var m: Menu = .{};
    m.right(1);
    try testing.expect(!m.editing); // they aren't selected
    m.show(.seed);
    m.right(1);
    try testing.expect(m.editing and m.number.cursor == 0);
    m.right(1);
    m.down(-1);
    try testing.expectEqual(world_seed + 10_000, m.number.value());
    try testing.expectEqual(Item.digits, m.selected);
    m.back();
    m.down(1);
    try testing.expectEqual(Item.random_seed, m.selected);
    m.right(1);
    try testing.expect(!m.editing);
    m.typeDigit(5); // from any item of the page
    try testing.expect(m.editing and m.selected == .digits);
    try testing.expectEqual(world_seed + 50_000, m.number.value());
}
const world_seed = @import("world.zig").default_seed;

test "a click picks an item, or steps a digit" {
    var m: Menu = .{};
    m.show(.seed);
    try testing.expectEqual(null, m.click(.{ .item = .digits }));
    try testing.expect(!m.editing);
    try testing.expectEqual(null, m.click(.{ .item = .digits, .digit = .{ .n = 0, .by = 1 } }));
    try testing.expect(m.editing);
    try testing.expectEqual(world_seed + 100_000, m.number.value());
    try testing.expectEqual(Item.back, m.click(.{ .item = .back }).?);
    try testing.expect(!m.editing);
}

test "every line of text fits its buffer" {
    var buf: [max_line]u8 = undefined;
    for (every_page) |m| if (m.page != .controls) for (0..m.lines()) |n| {
        try testing.expect(m.line(n, &buf).len > 0);
    };
}
