//! The dig rule: how deep the shovel digs a cell, and when it can't.
//!
//! A dig lowers a cell by `Edits.dig_depth`, but never below its lowest
//! neighbour (so it never makes a pit) nor below `world.min_height`. The
//! new height of a cell dug down to its lowest neighbour is that
//! neighbour's height exactly, bit for bit, so the two read as level.
//!
//! A cell can't be dug when it is at or below its lowest neighbour, at
//! `world.min_height` (`floor`), when it or a neighbour isn't loaded
//! (`no_cell`), or when a youth, adult or ancient shroom stands on a part
//! the dig touches (`shroom`, `blocks`). Infants and stones never stop a
//! dig; it clears them. Heights are the current ones, edits included.
const std = @import("std");
const Hex = @import("Hex.zig");
const Shroom = @import("Shroom.zig");
const Terrain = @import("Terrain.zig");
const shrooms = @import("shrooms.zig");
const world = @import("world.zig");

/// What a dig of one cell would do.
pub const Verdict = union(enum) {
    /// It can be dug: its new height, in metres.
    can_dig: f32,
    /// At or below its lowest neighbour, or at `world.min_height`.
    floor,
    /// A youth, adult or ancient shroom stands on a part the dig touches.
    /// `verdict` and `verdictAt` never give it: their caller checks the
    /// shrooms (`blocks`) of a cell they find `can_dig`.
    shroom,
    /// The cell or one of its neighbours isn't loaded.
    no_cell,
};

/// The height half of the rule.
/// @param h_cell {f32} the cell's current height, m.
/// @param neighbours {[6]?f32} its 6 neighbours' current heights, m; null
///   for one that isn't loaded.
/// @returns {Verdict} `no_cell` if any neighbour is null (checked first),
///   else `floor` or `can_dig` with the new height,
///   `@max(Edits.dug(h_cell), h_lowest)`.
pub fn verdict(h_cell: f32, neighbours: [6]?f32) Verdict {
    _ = h_cell;
    _ = neighbours;
    return .{ .can_dig = std.math.nan(f32) }; // TODO(#33): stub
}

/// `verdict` for loaded cell `cell` of `terrain`, from its own and its 6
/// neighbours' face heights (`Terrain.faceRim`).
/// @param terrain {*const Terrain} the loaded chunks, edits included.
/// @param cell {Hex} the cell to dig.
/// @returns {Verdict} `no_cell` if `cell` isn't loaded, else `verdict`.
pub fn verdictAt(terrain: *const Terrain, cell: Hex) Verdict {
    _ = terrain;
    _ = cell;
    return .{ .can_dig = std.math.nan(f32) }; // TODO(#33): stub
}

/// Whether `shroom` stops a dig of `cell`: it is a youth, adult or ancient,
/// and the dig would clear it (`shrooms.clearedBy`). An infant never does.
/// @param terrain {*const Terrain} holds the shroom's cell.
/// @param cell {Hex} the cell to dig.
/// @param shroom {Shroom} a placed shroom.
/// @returns {bool} true if the dig must not happen.
pub fn blocks(terrain: *const Terrain, cell: Hex, shroom: Shroom) bool {
    _ = terrain;
    _ = cell;
    _ = shroom;
    return false; // TODO(#33): stub
}

const testing = std.testing;
const Chunk = @import("Chunk.zig");
const Stone = @import("Stone.zig");
const Species = @import("Species.zig");
const stones = @import("stones.zig");
const test_data = @import("test_data.zig");

fn fixtureTerrain(chunk: Chunk) !Terrain {
    var t: Terrain = .init(testing.allocator, world.chunk_radius, world.hex_size);
    errdefer t.deinit();
    try t.insert(chunk);
    return t;
}

/// Six neighbours at `lowest` and higher, the lowest not first.
fn around(lowest: f32) [6]?f32 {
    return .{ lowest + 2, lowest + 0.5, lowest, lowest + 3, lowest + 0.1, lowest + 1 };
}

test "verdict: a dig goes 1 m down when the lowest neighbour is far below" {
    if (true) return error.SkipZigTest; // TODO(#33): remove when the dig rule is implemented
    try testing.expectEqual(Verdict{ .can_dig = 9 }, verdict(10, around(7)));
    try testing.expectEqual(Verdict{ .can_dig = 4 }, verdict(5, around(4)));
}

test "verdict: a dig stops level with the lowest neighbour, bit for bit" {
    if (true) return error.SkipZigTest; // TODO(#33): remove when the dig rule is implemented
    try testing.expectEqual(Verdict{ .can_dig = 4.9 }, verdict(5.3, around(4.9)));
    // 0.9 - (0.9 - 0.1) is 0.100000024 in f32: the depth must not be subtracted.
    try testing.expectEqual(Verdict{ .can_dig = 0.1 }, verdict(0.9, around(0.1)));
}

test "verdict: floor when level with the lowest neighbour or below it" {
    if (true) return error.SkipZigTest; // TODO(#33): remove when the dig rule is implemented
    try testing.expectEqual(Verdict.floor, verdict(8, around(8)));
    try testing.expectEqual(Verdict.floor, verdict(7, around(7.5)));
    try testing.expectEqual(Verdict.floor, verdict(12, @splat(12)));
}

test "verdict: no_cell when a neighbour isn't loaded, whatever the heights" {
    if (true) return error.SkipZigTest; // TODO(#33): remove when the dig rule is implemented
    for (0..6) |k| {
        var n = around(3);
        n[k] = null;
        try testing.expectEqual(Verdict.no_cell, verdict(10, n));
        try testing.expectEqual(Verdict.no_cell, verdict(3, n));
    }
    try testing.expectEqual(Verdict.no_cell, verdict(world.min_height, @splat(null)));
}

test "verdict: clamped at world.min_height, floor there" {
    if (true) return error.SkipZigTest; // TODO(#33): remove when the dig rule is implemented
    const m = world.min_height;
    try testing.expectEqual(Verdict{ .can_dig = m }, verdict(m + 0.5, @splat(m)));
    // Neighbours below the floor can't be generated, but the clamp holds.
    try testing.expectEqual(Verdict{ .can_dig = m }, verdict(m + 0.25, around(m - 2)));
    try testing.expectEqual(Verdict.floor, verdict(m, around(m - 1)));
}

test "verdictAt: the fixture's cells, by their own and their neighbours' heights" {
    if (true) return error.SkipZigTest; // TODO(#33): remove when the dig rule is implemented
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain = try fixtureTerrain(chunk);
    defer terrain.deinit();
    var counts: std.EnumArray(std.meta.Tag(Verdict), usize) = .initFill(0);
    for (chunk.cells) |c| {
        const v = verdictAt(&terrain, c.hex());
        counts.getPtr(v).* += 1;
        var n: [6]?f32 = undefined;
        for (c.hex().neighbors(), &n) |h, *y| y.* = if (chunk.cellIndex(h)) |i| chunk.cells[i].height else null;
        try testing.expectEqual(verdict(c.height, n), v);
    }
    // Edge cells border unloaded ground; inner ones dig or sit low.
    try testing.expect(counts.get(.no_cell) > 0);
    try testing.expect(counts.get(.can_dig) > 0);
    try testing.expect(counts.get(.floor) > 0);
    try testing.expectEqual(0, counts.get(.shroom));
    try testing.expectEqual(Verdict.no_cell, verdictAt(&terrain, .{ .q = 500, .r = 0 }));
}

test "blocks: youth, adults and ancients on a part the dig touches; never infants" {
    if (true) return error.SkipZigTest; // TODO(#33): remove when the dig rule is implemented
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain = try fixtureTerrain(chunk);
    defer terrain.deinit();
    var stone_list: std.ArrayListUnmanaged(Stone) = .empty;
    defer stone_list.deinit(testing.allocator);
    var list: std.ArrayListUnmanaged(Shroom) = .empty;
    defer list.deinit(testing.allocator);
    try stones.forChunk(.{}, chunk, test_data.NoEdits{}, testing.allocator, &stone_list);
    try shrooms.forChunk(.{}, chunk, test_data.NoEdits{}, &stone_list, testing.allocator, &list);
    var touching: usize = 0;
    var apart: usize = 0;
    for (list.items) |placed| {
        const far = placed.cell.add(.{ .q = 2, .r = 0 });
        const nb = placed.cell.neighbors();
        var cleared: [6]bool = undefined;
        for (nb, &cleared) |n, *c| {
            c.* = shrooms.clearedBy(&terrain, n, placed);
            if (c.*) touching += 1 else apart += 1;
        }
        // Every age on the same real part: only the age decides.
        for (std.enums.values(Species.Age)) |age| {
            var sh = placed;
            sh.age = age;
            const big = age != .infant;
            // Its own cell's dig always clears it.
            try testing.expectEqual(big, blocks(&terrain, sh.cell, sh));
            for (nb, cleared) |n, c| try testing.expectEqual(big and c, blocks(&terrain, n, sh));
            try testing.expect(!blocks(&terrain, far, sh));
        }
    }
    // Both kinds of neighbour dig are met: one clearing the shroom, one not.
    try testing.expect(touching > 0 and apart > 0);
}
