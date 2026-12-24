//! The pause menu's state: whether it is open (the game is then paused),
//! its stack of items, the one selected, and where each lies on screen.
//! Drawing is in `render/menu.zig`; what an item does is in `main.zig`.
const std = @import("std");
const Menu = @This();

/// The items, top to bottom.
pub const Item = enum {
    @"resume",
    free_mouse,
    auto_walk,
    outline,
    fullscreen,
    info,
    hint,
    back_to_spawn,
    end_game,

    /// The key that does the same without the menu, as its upper-case
    /// letter (also raylib's key code). Resume's Escape is no letter.
    pub fn key(i: Item) ?u8 {
        return switch (i) {
            .@"resume", .end_game => null,
            .free_mouse => 'M',
            .auto_walk => 'R',
            .outline => 'O',
            .fullscreen => 'L',
            .info => 'I',
            .hint => 'H',
            .back_to_spawn => 'B',
        };
    }
};

pub const items = std.enums.values(Item);

open: bool = false,
selected: Item = .@"resume",

/// Opens it, with the first item selected, or closes it.
pub fn toggle(m: *Menu) void {
    m.* = .{ .open = !m.open };
}

/// Moves the selection `by` items down (negative: up), wrapping round.
pub fn move(m: *Menu, by: i32) void {
    const at: i32 = @intCast(@backingInt(m.selected));
    m.selected = items[@intCast(@mod(at + by, @as(i32, items.len)))];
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

/// The title over the stack of items, centred on the screen.
pub const Layout = struct {
    // In units: one unit is an item's text size.
    const width = 15;
    const title_height = 3;
    const title_gap = 1;
    const item_height = 1.5;
    const item_gap = 0.25;
    const height = title_height + title_gap + @as(comptime_float, items.len) * (item_height + item_gap) - item_gap;
    // Kept free round it, in units.
    const margin = 1;
    /// A unit is at most this part of the screen's height, so the menu
    /// doesn't fill a big window.
    const max_unit = 1.0 / 22.0;

    /// Text size of an item, px.
    unit: f32,
    /// Top left corner, px.
    x: f32,
    y: f32,

    /// @param screen {[2]f32} the window's size, px.
    pub fn init(screen: [2]f32) Layout {
        const unit = @max(1, @floor(@min(
            screen[1] * max_unit,
            @min(screen[0] / (width + 2 * margin), screen[1] / (height + 2 * margin)),
        )));
        return .{
            .unit = unit,
            .x = @floor((screen[0] - width * unit) / 2),
            .y = @floor((screen[1] - height * unit) / 2),
        };
    }

    pub fn title(l: Layout) Rect {
        return .{ .x = l.x, .y = l.y, .w = width * l.unit, .h = title_height * l.unit };
    }

    pub fn item(l: Layout, i: Item) Rect {
        const n: f32 = @floatFromInt(@backingInt(i));
        return .{
            .x = l.x,
            .y = l.y + (title_height + title_gap + n * (item_height + item_gap)) * l.unit,
            .w = width * l.unit,
            .h = item_height * l.unit,
        };
    }

    /// The item at a point on screen, null between and outside them.
    pub fn itemAt(l: Layout, at: [2]f32) ?Item {
        for (items) |i| if (l.item(i).contains(at)) return i;
        return null;
    }
};

const testing = std.testing;

test "hidden by default; resume first, end game last" {
    const m: Menu = .{};
    try testing.expect(!m.open);
    try testing.expectEqual(Item.@"resume", items[0]);
    try testing.expectEqual(Item.end_game, items[items.len - 1]);
}

test "opening selects the first item; moving wraps" {
    var m: Menu = .{};
    m.toggle();
    try testing.expect(m.open);
    m.move(-1);
    try testing.expectEqual(Item.end_game, m.selected);
    m.toggle();
    m.toggle();
    try testing.expectEqual(Item.@"resume", m.selected);
    m.move(1);
    try testing.expectEqual(Item.free_mouse, m.selected);
    m.move(items.len);
    try testing.expectEqual(Item.free_mouse, m.selected);
}

test "no two items share a key" {
    for (items, 0..) |a, n| for (items[n + 1 ..]) |b|
        if (a.key()) |k| try testing.expect(k != b.key());
}

test "the layout stays on the screen, and a point finds its item" {
    for ([_][2]f32{ .{ 800, 450 }, .{ 390, 844 }, .{ 844, 390 }, .{ 2560, 1440 } }) |screen| {
        const l: Layout = .init(screen);
        try testing.expect(l.title().x >= 0 and l.title().y >= 0);
        const last = l.item(.end_game);
        try testing.expect(last.x + last.w <= screen[0] and last.y + last.h <= screen[1]);
        for (items) |i| {
            const r = l.item(i);
            try testing.expectEqual(i, l.itemAt(.{ r.x + r.w / 2, r.y + r.h / 2 }));
            try testing.expectEqual(null, l.itemAt(.{ r.x + r.w / 2, r.y + r.h + 1 }));
        }
        try testing.expectEqual(null, l.itemAt(.{ l.title().x + 1, l.title().y + 1 }));
    }
}
