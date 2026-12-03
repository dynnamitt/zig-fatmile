//! The dig rule: how deep the shovel digs a cell, and when it can't.
//!
//! A dig lowers a cell by `Edits.dig_depth`, but never below its nearest
//! lower neighbour (the highest of those below it: its targets, all of
//! them when tied) nor below `world.min_height`. The new height of a cell
//! dug down to its targets is their height exactly, bit for bit, so they
//! read as level. The shovel's arrows run along the gap quads to the
//! targets (`gaps`).
//!
//! A cell can't be dug when it is at or below its lowest neighbour, at
//! `world.min_height` (`floor`), when it or a neighbour isn't loaded
//! (`no_cell`), or when a youth, adult or ancient shroom stands on a part
//! the dig touches (`shroom`, `blocks`). Infants and stones never stop a
//! dig; it clears them. Heights are the current ones, edits included.
const std = @import("std");
const Blockers = @import("Blockers.zig");
const Edits = @import("Edits.zig");
const Hex = @import("Hex.zig");
const Shroom = @import("Shroom.zig");
const Terrain = @import("Terrain.zig");
const Chunk = @import("Chunk.zig");
const Vec3 = @import("vec.zig").Vec3;
const shrooms = @import("shrooms.zig");
const world = @import("world.zig");

/// What a dig of one cell would do.
pub const Verdict = union(enum) {
    /// It can be dug: how.
    can_dig: Dig,
    /// At or below its lowest neighbour, or at `world.min_height`.
    floor,
    /// A youth, adult or ancient shroom stands on a part the dig touches
    /// (`blocks`). Only `verdictAt` gives it.
    shroom,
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

/// At most this many gaps: one per neighbour.
pub const max_gaps = 6;

/// The gap quad between a cell's face and a neighbour's, seen from above,
/// for the shovel's arrows: from the midpoint of the cell's face edge that
/// faces the neighbour to the neighbour's, and each edge's half length.
pub const Gap = struct {
    from: Vec3,
    to: Vec3,
    half_from: f32,
    half_to: f32,
};

/// The gaps from loaded cell `cell` to its targets `toward` (`Dig.toward`).
/// @param terrain {*const Terrain} holds `cell` and its neighbours.
/// @param out {*[max_gaps]Gap} where they are written.
/// @returns {[]Gap} one per bit of `toward`, in `Hex.neighbors` order, a
///   prefix of `out`; none where neither cell of the quad is loaded.
pub fn gaps(terrain: *const Terrain, cell: Hex, toward: u6, out: *[max_gaps]Gap) []Gap {
    var n: usize = 0;
    for (cell.neighbors(), 0..) |nb, i| {
        if (toward >> @intCast(i) & 1 == 0) continue;
        out[n] = gapTo(terrain, cell, nb) orelse continue;
        n += 1;
    }
    return out[0..n];
}

/// The gap quad between `cell` and neighbour `nb`, read from the one of
/// them that owns it (`Chunk.quadCorners`: `d`–`a` along the owner's side,
/// `b`–`c` along the other's).
fn gapTo(terrain: *const Terrain, cell: Hex, nb: Hex) ?Gap {
    for ([2][2]Hex{ .{ cell, nb }, .{ nb, cell } }, [2]bool{ false, true }) |pair, flip| {
        const quads = (terrain.cellTris(pair[0]) orelse continue)[Chunk.face_tris..][0..Chunk.quad_tris];
        for (0..Chunk.quad_tris / 2) |k| {
            const a, const b, const c, const d = Chunk.quadCorners(quads[k * 2 ..][0..2].*);
            if (!Hex.fromWorld(b.x, b.z, terrain.hex_size).eql(pair[1])) continue;
            const own: [2]Vec3 = .{ d, a };
            const other: [2]Vec3 = .{ b, c };
            const from, const to = if (flip) .{ other, own } else .{ own, other };
            return .{ .from = mid(from), .to = mid(to), .half_from = halfLength(from), .half_to = halfLength(to) };
        }
    }
    return null;
}

/// A circle seen from above, centre `x`, `z`, round every gap's ends and
/// their half widths: the shader skips the arrows outside it.
pub const Bound = struct { x: f32, z: f32, radius: f32 };

/// The circle round `list`, centred on the mean of its ends.
/// @param list {[]const Gap} the gaps, from `gaps`.
/// @returns {Bound} the circle; radius 0 at the origin for none.
pub fn bound(list: []const Gap) Bound {
    if (list.len == 0) return .{ .x = 0, .z = 0, .radius = 0 };
    var x: f32 = 0;
    var z: f32 = 0;
    for (list) |g| {
        x += g.from.x + g.to.x;
        z += g.from.z + g.to.z;
    }
    const k: f32 = @floatFromInt(2 * list.len);
    const c: Vec3 = .{ .x = x / k, .y = 0, .z = z / k };
    var r: f32 = 0;
    for (list) |g| r = @max(r, g.from.planDistance(c) + g.half_from, g.to.planDistance(c) + g.half_to);
    return .{ .x = c.x, .z = c.z, .radius = r };
}

fn mid(e: [2]Vec3) Vec3 {
    return e[0].add(e[1]).scale(0.5);
}

fn halfLength(e: [2]Vec3) f32 {
    return e[1].sub(e[0]).length() / 2;
}

/// The whole rule for loaded cell `cell` of `terrain`: `verdict` from its
/// own and its 6 neighbours' face heights (`Terrain.faceRim`), and for a
/// `can_dig` cell `shroom` if a shroom in a chunk holding it `blocks` it.
/// @param terrain {*const Terrain} the loaded chunks, edits included.
/// @param cell {Hex} the cell to dig.
/// @param blockers {*const Blockers} the chunks' placed shrooms.
/// @param holding {[]const Hex} the chunks a dig of `cell` rebuilds
///   (`Edits.chunksHolding`).
/// @returns {Verdict} `no_cell` if `cell` isn't loaded or a holding chunk
///   has no shrooms placed yet, else `shroom` or `verdict`.
pub fn verdictAt(terrain: *const Terrain, cell: Hex, blockers: *const Blockers, holding: []const Hex) Verdict {
    const h = (terrain.faceRim(cell) orelse return .no_cell)[0].y;
    var n: [6]?f32 = undefined;
    for (cell.neighbors(), &n) |nb, *y| y.* = if (terrain.faceRim(nb)) |rim| rim[0].y else null;
    const v = verdict(h, n);
    if (v != .can_dig) return v;
    for (holding) |c| {
        // A chunk without its shrooms yet would place them after the dig,
        // skipping the dug parts, so a blocking shroom would never show.
        const list = blockers.by_chunk.get(c) orelse return .no_cell;
        for (list) |s| if (blocks(terrain, cell, s)) return .shroom;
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
    try testing.expectEqual(0, counts.get(.shroom));
    try testing.expectEqual(Verdict.no_cell, verdictAt(&terrain, .{ .q = 500, .r = 0 }, &no_blockers, &.{}));
}

const no_blockers: Blockers = .init(testing.allocator);

test "verdictAt: shroom where a placed big shroom blocks, no_cell while a holding chunk has none placed" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain = try fixtureTerrain(chunk);
    defer terrain.deinit();
    var stone_list: std.ArrayListUnmanaged(Stone) = .empty;
    defer stone_list.deinit(testing.allocator);
    var list: std.ArrayListUnmanaged(Shroom) = .empty;
    defer list.deinit(testing.allocator);
    var tree_list: std.ArrayListUnmanaged(@import("Tree.zig")) = .empty;
    defer tree_list.deinit(testing.allocator);
    try @import("props.zig").forChunk(chunk, test_data.NoEdits{}, testing.allocator, &stone_list, &list, &tree_list);
    var b: Blockers = .init(testing.allocator);
    defer b.deinit();
    const holding = &.{chunk.coord};
    var blocked: usize = 0;
    for (chunk.cells) |c| {
        const plain = verdictAt(&terrain, c.hex(), &no_blockers, &.{});
        if (plain != .can_dig) continue;
        try testing.expectEqual(Verdict.no_cell, verdictAt(&terrain, c.hex(), &b, holding));
        try b.set(chunk.coord, list.items);
        defer b.remove(chunk.coord);
        var any = false;
        for (list.items) |s| any = any or blocks(&terrain, c.hex(), s);
        const v = verdictAt(&terrain, c.hex(), &b, holding);
        try testing.expectEqual(if (any) Verdict.shroom else plain, v);
        blocked += @intFromBool(any);
    }
    try testing.expect(blocked > 0);
}

test "gaps: one per target, from the cell's facing edge to the neighbour's" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain = try fixtureTerrain(chunk);
    defer terrain.deinit();
    // An inner cell: its neighbours are own cells too.
    const cell = for (chunk.cells) |cl| {
        for (cl.hex().neighbors()) |nb| {
            if (chunk.cellIndex(nb) == null) break;
        } else break cl;
    } else unreachable;
    const c = cell.hex().toWorld(world.hex_size);
    var buf: [max_gaps]Gap = undefined;
    try testing.expectEqual(0, gaps(&terrain, cell.hex(), 0, &buf).len);
    try testing.expectEqual(0, gaps(&terrain, .{ .q = 500, .r = 0 }, 0b111111, &buf).len);
    const all = gaps(&terrain, cell.hex(), 0b111111, &buf);
    try testing.expectEqual(6, all.len);
    for (all, cell.hex().neighbors()) |g, nb| {
        const n = nb.toWorld(world.hex_size);
        const nbr = chunk.cells[chunk.cellIndex(nb).?].radius;
        // A face edge is as long as its cell's radius.
        try testing.expectApproxEqAbs(cell.radius / 2, g.half_from, 1e-3);
        try testing.expectApproxEqAbs(nbr / 2, g.half_to, 1e-3);
        // Both midpoints lie on the line between the centres, `from` first.
        const axis = Vec3{ .x = n[0] - c[0], .y = 0, .z = n[1] - c[1] };
        for ([_]Vec3{ g.from, g.to }) |p| {
            const d = Vec3{ .x = p.x - c[0], .y = 0, .z = p.z - c[1] };
            try testing.expectApproxEqAbs(0, d.cross(axis).length() / axis.length(), 1e-3);
        }
        const along = Vec3{ .x = g.to.x - g.from.x, .y = 0, .z = g.to.z - g.from.z };
        try testing.expect(along.dot(axis) > 0);
    }
    // One bit: that neighbour's gap alone.
    const one = gaps(&terrain, cell.hex(), 0b000100, &buf);
    try testing.expectEqual(1, one.len);
    try testing.expectEqual(all[2], one[0]);
}

test "bound: holds every gap's edge corners, seen from above" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain = try fixtureTerrain(chunk);
    defer terrain.deinit();
    try testing.expectEqual(0, bound(&.{}).radius);
    var buf: [max_gaps]Gap = undefined;
    for (chunk.cells) |cell| {
        for ([_]u6{ 0b000001, 0b001010, 0b111111 }) |toward| {
            const list = gaps(&terrain, cell.hex(), toward, &buf);
            if (list.len == 0) continue;
            const b = bound(list);
            const c: Vec3 = .{ .x = b.x, .y = 0, .z = b.z };
            // A corner lies half the edge's length either side of its midpoint.
            for (list) |g| for ([_]Vec3{ g.from, g.to }, [_]f32{ g.half_from, g.half_to }) |m, h| {
                try testing.expect(m.planDistance(c) + h <= b.radius + 1e-4);
            };
        }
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
    var tree_list: std.ArrayListUnmanaged(@import("Tree.zig")) = .empty;
    defer tree_list.deinit(testing.allocator);
    try @import("props.zig").forChunk(chunk, test_data.NoEdits{}, testing.allocator, &stone_list, &list, &tree_list);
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
