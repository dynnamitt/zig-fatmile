//! The world's number as the menu's Seed page shows and edits it: a row of
//! decimal digits with a cursor on one of them.
const std = @import("std");
const world = @import("world.zig");
const SeedEntry = @This();

/// How many digits: they give `0..world.seed_count - 1`.
pub const len = 6;
comptime {
    std.debug.assert(std.math.pow(u32, 10, len) == world.seed_count);
}

/// ASCII digits, the highest first.
digits: [len]u8 = digitsOf(world.default_seed),
/// The digit that `step` and `put` change.
cursor: usize = 0,

pub fn value(e: SeedEntry) u32 {
    var v: u32 = 0;
    for (e.digits) |d| v = v * 10 + (d - '0');
    return v;
}

/// Shows `number`, below `world.seed_count`.
pub fn set(e: *SeedEntry, number: u32) void {
    e.digits = digitsOf(number);
}

/// Adds `by` to the digit at the cursor, which wraps and carries nothing.
pub fn step(e: *SeedEntry, by: i32) void {
    const d = &e.digits[e.cursor];
    d.* = '0' + @as(u8, @intCast(@mod(@as(i32, d.* - '0') + by, 10)));
}

/// Moves the cursor `by` digits to the right (negative: left), wrapping.
pub fn move(e: *SeedEntry, by: i32) void {
    e.cursor = @intCast(@mod(@as(i32, @intCast(e.cursor)) + by, len));
}

/// Puts `digit` (`0..9`) at the cursor and moves on to the next.
pub fn put(e: *SeedEntry, digit: u8) void {
    e.digits[e.cursor] = '0' + digit;
    e.move(1);
}

fn digitsOf(number: u32) [len]u8 {
    std.debug.assert(number < world.seed_count);
    var out: [len]u8 = undefined;
    var v = number;
    for (0..len) |i| {
        out[len - 1 - i] = '0' + @as(u8, @intCast(v % 10));
        v /= 10;
    }
    return out;
}

const testing = std.testing;

test "starts on the default world; set and value agree" {
    var e: SeedEntry = .{};
    try testing.expectEqual(world.default_seed, e.value());
    for ([_]u32{ 0, 7, 120_034, world.seed_count - 1 }) |n| {
        e.set(n);
        try testing.expectEqual(n, e.value());
    }
}

test "a digit steps round without a carry; the cursor wraps" {
    var e: SeedEntry = .{};
    e.set(190_000);
    e.move(1);
    e.step(1);
    try testing.expectEqual(100_000, e.value());
    e.step(-1);
    try testing.expectEqual(190_000, e.value());
    e.move(-2);
    try testing.expectEqual(len - 1, e.cursor);
}

test "typing fills in the number from the left" {
    var e: SeedEntry = .{};
    for ([_]u8{ 1, 2, 3, 4, 5, 6 }) |d| e.put(d);
    try testing.expectEqual(123_456, e.value());
    try testing.expectEqual(0, e.cursor);
}
