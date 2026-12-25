//! The dig rule: how deep the shovel digs a cell, and when it can't.
//!
//! A dig lowers a cell by `Edits.dig_depth`, but never below its nearest
//! lower neighbour (the highest of those below it: its targets, all of
//! them when tied) nor below `world.min_height`. The new height of a cell
//! dug down to its targets is their height exactly, bit for bit, so they
//! read as level. The shovel's arrows run over its face
//! towards the targets (`face`).
//!
//! A cell can't be dug when it is at or below its lowest neighbour, at
//! `world.min_height` (`floor`), when it or a neighbour isn't loaded
//! (`no_cell`), or when something a dig can't clear stands there (`blocked`):
//! a tree on the cell (beside one is fine, as its trunk keeps to its own
//! top), or a youth, adult or ancient shroom on a part the dig touches
//! (`blocks`). Infants and stones never stop a dig; it clears them. Heights
//! are the current ones, edits included.
const std = @import("std");
const Blockers = @import("Blockers.zig");
const Edits = @import("Edits.zig");
const Hex = @import("Hex.zig");
const Shroom = @import("Shroom.zig");
const Terrain = @import("Terrain.zig");
const Vec3 = @import("vec.zig").Vec3;
const shrooms = @import("shrooms.zig");
const world = @import("world.zig");

/// What a dig of one cell would do.
pub const Verdict = union(enum) {
    /// It can be dug: how.
    can_dig: Dig,
    /// At or below its lowest neighbour, or at `world.min_height`.
    floor,
    /// A tree stands on it, or a youth, adult or ancient shroom on a part the
    /// dig touches (`blocks`). Only `verdictAt` gives it.
    blocked,
    /// The cell or one of its neighbours isn't loaded.
    no_cell,
};

/// A dig a cell can take.
pub const Dig = struct {
    /// The cell's new height, m.
    height: f32,
    /// Its targets: bit `i` for `Hex.neighbors()[i]`.
    toward: u6,
};

/// The height half of the rule.
/// @param h_cell {f32} the cell's current height, m.
/// @param neighbours {[6]?f32} its 6 neighbours' current heights, m; null
///   for one that isn't loaded.
/// @returns {Verdict} `no_cell` if any neighbour is null (checked first),
///   else `floor` or `can_dig` with the new height,
///   `@max(Edits.dug(h_cell), h_target)`, and the targets: the neighbours
///   below `h_cell` at the highest height among them.
pub fn verdict(h_cell: f32, neighbours: [6]?f32) Verdict {
    var target = -std.math.inf(f32);
    for (neighbours) |n| {
        const h = n orelse return .no_cell;
        if (h < h_cell) target = @max(target, h);
    }
    if (target == -std.math.inf(f32) or h_cell <= world.min_height) return .floor;
    var toward: u6 = 0;
    for (neighbours, 0..) |n, i| toward |= @as(u6, @intFromBool(n.? == target)) << @intCast(i);
    return .{ .can_dig = .{ .height = @max(Edits.dug(h_cell), target), .toward = toward } };
}

/// At most this many targets: one per neighbour.
pub const max_targets = 6;

/// A cell's flat face, a regular hexagon, and where its targets lie, for
/// the shovel's arrows.
pub const Face = struct {
    centre: Vec3,
    /// Centre to corner; also each edge's length.
    radius: f32,
    /// Unit x and z from the centre straight out over the edge facing each
    /// target; the first `n` are in use.
    dirs: [max_targets][2]f32,
    n: u8,
};

/// The face of loaded cell `cell` and the directions to its targets
/// `toward` (`Dig.toward`), in `Hex.neighbors` order.
/// @param terrain {*const Terrain} holds `cell`.
/// @returns {?Face} null if `cell` isn't loaded.
pub fn face(terrain: *const Terrain, cell: Hex, toward: u6) ?Face {
    const rim = terrain.faceRim(cell) orelse return null;
    const centre = rim[0].add(rim[3]).scale(0.5);
    var f: Face = .{ .centre = centre, .radius = rim[0].planDistance(centre), .dirs = undefined, .n = 0 };
    const from = cell.toWorld(terrain.hex_size);
    for (cell.neighbors(), 0..) |nb, i| {
        if (toward >> @intCast(i) & 1 == 0) continue;
        const to = nb.toWorld(terrain.hex_size);
        const out = (Vec3{ .x = to[0] - from[0], .y = 0, .z = to[1] - from[1] }).normalize();
        f.dirs[f.n] = .{ out.x, out.z };
        f.n += 1;
    }
    return f;
}

/// The whole rule for loaded cell `cell` of `terrain`: `verdict` from its
/// own and its 6 neighbours' face heights (`Terrain.faceRim`), and for a
/// `can_dig` cell `blocked` if a tree stands on it, or a shroom in a chunk
/// holding it `blocks` it.
/// @param terrain {*const Terrain} the loaded chunks, edits included.
/// @param cell {Hex} the cell to dig.
/// @param blockers {*const Blockers} the chunks' placed shrooms.
/// @param holding {[]const Hex} the chunks a dig of `cell` rebuilds
///   (`Edits.chunksHolding`).
/// @returns {Verdict} `no_cell` if `cell` isn't loaded or a holding chunk
///   has no shrooms placed yet, else `blocked` or `verdict`.
pub fn verdictAt(terrain: *const Terrain, cell: Hex, blockers: *const Blockers, holding: []const Hex) Verdict {
    const h = (terrain.faceRim(cell) orelse return .no_cell)[0].y;
    var n: [6]?f32 = undefined;
    for (cell.neighbors(), &n) |nb, *y| y.* = if (terrain.faceRim(nb)) |rim| rim[0].y else null;
    const v = verdict(h, n);
    if (v != .can_dig) return v;
    for (holding) |c| {
        // A chunk without its shrooms yet would place them after the dig,
        // skipping the dug parts, so a blocking shroom would never show.
        const standing = blockers.by_chunk.get(c) orelse return .no_cell;
        for (standing.trees) |t| if (t.cell.eql(cell)) return .blocked;
        for (standing.shrooms) |s| if (blocks(terrain, cell, s)) return .blocked;
    }
    return v;
}

/// Whether `shroom` stops a dig of `cell`: it is a youth, adult or ancient,
/// and the dig would clear it (`shrooms.clearedBy`). An infant never does.
/// @param terrain {*const Terrain} holds the shroom's cell.
/// @param cell {Hex} the cell to dig.
/// @param shroom {Shroom} a placed shroom.
/// @returns {bool} true if the dig must not happen.
pub fn blocks(terrain: *const Terrain, cell: Hex, shroom: Shroom) bool {
    return shroom.age != .infant and shrooms.clearedBy(terrain, cell, shroom);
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

fn canDig(height: f32, toward: u6) Verdict {
    return .{ .can_dig = .{ .height = height, .toward = toward } };
}

test "verdict: a dig goes 0.5 m down when the nearest lower neighbour is further" {
    // around(7) round 10: 9, 7.5, 7, 10, 7.1, 8; the nearest lower is 9.
    try testing.expectEqual(canDig(9.5, 0b000001), verdict(10, around(7)));
    try testing.expectEqual(canDig(9.5, 0b000001), verdict(10, .{ 9, 0, 0, 0, 0, 0 }));
}

test "verdict: a dig stops level with the nearest lower neighbour, not the lowest, bit for bit" {
    // around(4) round 5: 6, 4.5, 4, 7, 4.1, 5.
    try testing.expectEqual(canDig(4.5, 0b000010), verdict(5, around(4)));
    try testing.expectEqual(canDig(4.9, 0b000100), verdict(5.3, .{ 7, 1, 4.9, 6, 2, 8 }));
    // 0.9 - (0.9 - 0.6) isn't 0.6 in f32: the depth must not be subtracted.
    try testing.expectEqual(canDig(0.6, 0b100000), verdict(0.9, .{ 1, 2, 0.1, 0.9, 0.3, 0.6 }));
}

test "verdict: every neighbour tied at the target height is a target" {
    try testing.expectEqual(canDig(4.8, 0b010101), verdict(5, .{ 4.8, 3, 4.8, 9, 4.8, 1 }));
    try testing.expectEqual(canDig(4.5, 0b111111), verdict(5, @splat(1)));
}

test "verdict: floor when no neighbour is lower" {
    try testing.expectEqual(Verdict.floor, verdict(8, around(8)));
    try testing.expectEqual(Verdict.floor, verdict(7, around(7.5)));
    try testing.expectEqual(Verdict.floor, verdict(12, @splat(12)));
}

test "verdict: no_cell when a neighbour isn't loaded, whatever the heights" {
    for (0..6) |k| {
        var n = around(3);
        n[k] = null;
        try testing.expectEqual(Verdict.no_cell, verdict(10, n));
        try testing.expectEqual(Verdict.no_cell, verdict(3, n));
    }
    try testing.expectEqual(Verdict.no_cell, verdict(world.min_height, @splat(null)));
}

test "verdict: clamped at world.min_height, floor there" {
    const m = world.min_height;
    try testing.expectEqual(canDig(m, 0b111111), verdict(m + 0.5, @splat(m)));
    // Neighbours below the floor can't be generated, but the clamp holds.
    try testing.expectEqual(canDig(m, 0b000101), verdict(m + 0.25, .{ m - 1, m - 2, m - 1, m + 1, m - 3, m + 2 }));
    try testing.expectEqual(Verdict.floor, verdict(m, around(m - 1)));
}

test "verdictAt: the fixture's cells, by their own and their neighbours' heights" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain = try fixtureTerrain(chunk);
    defer terrain.deinit();
    var counts: std.EnumArray(std.meta.Tag(Verdict), usize) = .initFill(0);
    for (chunk.cells) |c| {
        const v = verdictAt(&terrain, c.hex(), &no_blockers, &.{});
        counts.getPtr(v).* += 1;
        var n: [6]?f32 = undefined;
        for (c.hex().neighbors(), &n) |h, *y| y.* = if (chunk.cellIndex(h)) |i| chunk.cells[i].height else null;
        try testing.expectEqual(verdict(c.height, n), v);
    }
    // Edge cells border unloaded ground; inner ones dig or sit low.
    try testing.expect(counts.get(.no_cell) > 0);
    try testing.expect(counts.get(.can_dig) > 0);
    try testing.expect(counts.get(.floor) > 0);
    try testing.expectEqual(0, counts.get(.blocked));
    try testing.expectEqual(Verdict.no_cell, verdictAt(&terrain, .{ .q = 500, .r = 0 }, &no_blockers, &.{}));
}

const no_blockers: Blockers = .init(testing.allocator);

test "verdictAt: blocked on the cell a tree stands on, not beside it" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain = try fixtureTerrain(chunk);
    defer terrain.deinit();
    var b: Blockers = .init(testing.allocator);
    defer b.deinit();
    const holding = &.{chunk.coord};
    var met: usize = 0;
    for (chunk.cells) |c| {
        const cell = c.hex();
        try b.set(chunk.coord, &.{}, &.{});
        if (verdictAt(&terrain, cell, &b, holding) != .can_dig) continue;
        met += 1;
        const at = cell.toWorld(world.hex_size);
        try b.set(chunk.coord, &.{.forTest(at[0], at[1], 0.8 * c.radius)}, &.{});
        try testing.expectEqual(Verdict.blocked, verdictAt(&terrain, cell, &b, holding));
        for (cell.neighbors()) |n| try testing.expect(verdictAt(&terrain, n, &b, holding) != .blocked);
    }
    try testing.expect(met > 0);
}

test "verdictAt: blocked where a placed big shroom blocks, no_cell while a holding chunk has none placed" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain = try fixtureTerrain(chunk);
    defer terrain.deinit();
    var stone_list: std.ArrayListUnmanaged(Stone) = .empty;
    defer stone_list.deinit(testing.allocator);
    var list: std.ArrayListUnmanaged(Shroom) = .empty;
    defer list.deinit(testing.allocator);
    var plants: std.ArrayListUnmanaged(@import("Plant.zig")) = .empty;
    defer plants.deinit(testing.allocator);
    try @import("props.zig").forChunk(.{}, chunk, test_data.NoEdits{}, .none, testing.allocator, &stone_list, &list, &plants);
    var b: Blockers = .init(testing.allocator);
    defer b.deinit();
    const holding = &.{chunk.coord};
    var blocked: usize = 0;
    for (chunk.cells) |c| {
        const plain = verdictAt(&terrain, c.hex(), &no_blockers, &.{});
        if (plain != .can_dig) continue;
        try testing.expectEqual(Verdict.no_cell, verdictAt(&terrain, c.hex(), &b, holding));
        try b.set(chunk.coord, &.{}, list.items);
        defer b.remove(chunk.coord);
        var any = false;
        for (list.items) |s| any = any or blocks(&terrain, c.hex(), s);
        const v = verdictAt(&terrain, c.hex(), &b, holding);
        try testing.expectEqual(if (any) Verdict.blocked else plain, v);
        blocked += @intFromBool(any);
    }
    try testing.expect(blocked > 0);
}

test "face: the cell's own hexagon, each direction straight over the edge facing its target" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain = try fixtureTerrain(chunk);
    defer terrain.deinit();
    try testing.expectEqual(null, face(&terrain, .{ .q = 500, .r = 0 }, 0b111111));
    for (chunk.cells) |cell| {
        const h = cell.hex();
        const c = h.toWorld(world.hex_size);
        try testing.expectEqual(0, face(&terrain, h, 0).?.n);
        const f = face(&terrain, h, 0b111111).?;
        try testing.expectEqual(6, f.n);
        try testing.expectApproxEqAbs(c[0], f.centre.x, 1e-3);
        try testing.expectApproxEqAbs(c[1], f.centre.z, 1e-3);
        try testing.expectApproxEqAbs(cell.height, f.centre.y, 1e-4);
        try testing.expectApproxEqAbs(cell.radius, f.radius, 1e-3);
        const rim = terrain.faceRim(h).?;
        for (f.dirs, h.neighbors()) |d, nb| {
            const n = nb.toWorld(world.hex_size);
            try testing.expect(d[0] * (n[0] - c[0]) + d[1] * (n[1] - c[1]) > 0);
            // √3/2 radii out lies the midpoint of one of the rim's edges.
            const out = f.radius * @sqrt(3.0) / 2.0;
            const at: Vec3 = .{ .x = f.centre.x + d[0] * out, .y = f.centre.y, .z = f.centre.z + d[1] * out };
            var nearest = std.math.inf(f32);
            for (rim, 0..) |a, k| nearest = @min(nearest, a.add(rim[(k + 1) % 6]).scale(0.5).planDistance(at));
            try testing.expectApproxEqAbs(0, nearest, 1e-3);
        }
        // One bit: that neighbour's direction alone.
        const one = face(&terrain, h, 0b000100).?;
        try testing.expectEqual(1, one.n);
        try testing.expectEqual(f.dirs[2], one.dirs[0]);
    }
}

test "blocks: youth, adults and ancients on a part the dig touches; never infants" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain = try fixtureTerrain(chunk);
    defer terrain.deinit();
    var stone_list: std.ArrayListUnmanaged(Stone) = .empty;
    defer stone_list.deinit(testing.allocator);
    var list: std.ArrayListUnmanaged(Shroom) = .empty;
    defer list.deinit(testing.allocator);
    var plants: std.ArrayListUnmanaged(@import("Plant.zig")) = .empty;
    defer plants.deinit(testing.allocator);
    try @import("props.zig").forChunk(.{}, chunk, test_data.NoEdits{}, .none, testing.allocator, &stone_list, &list, &plants);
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
