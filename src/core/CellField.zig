//! The cells of a chunk and of the 6 round it as generated, before any dig
//! (gen-ffi's `ac_cells_round`), whether those chunks are loaded or not:
//! what `trees` places by, so neighbouring chunks agree on every tree.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const Hex = @import("Hex.zig");
const world = @import("world.zig");
const CellField = @This();

/// Every cell within this many steps of the middle chunk's centre is held:
/// the nearest chunk past the 6 has its centre `3·radius + 2` away.
pub const rings: i32 = 2 * world.chunk_radius + 1;
const side: usize = 2 * rings + 1;

/// A cell's height and its hex top's radius, m.
pub const Cell = struct { height: f32, radius: f32 };

center: Hex,
cells: [side * side]?Cell,
/// The highest cell's height.
highest: f32,

/// @param coord {Hex} the middle chunk.
/// @param bytes {[]const u8} its `ac_cells_round`.
pub fn init(coord: Hex, bytes: []const u8) error{BadCells}!CellField {
    if (bytes.len % @sizeOf(Chunk.Cell) != 0) return error.BadCells;
    var f: CellField = .{ .center = coord.toHigherRes(world.chunk_radius), .cells = @splat(null), .highest = -std.math.inf(f32) };
    for (std.mem.bytesAsSlice(Chunk.Cell, bytes)) |c| {
        const i = f.index(c.hex()) orelse continue;
        f.cells[i] = .{ .height = c.height, .radius = c.radius };
        f.highest = @max(f.highest, c.height);
    }
    return f;
}

/// Cell `h`, or null if it's out of the field.
pub fn get(f: *const CellField, h: Hex) ?Cell {
    return f.cells[f.index(h) orelse return null];
}

fn index(f: *const CellField, h: Hex) ?usize {
    const q = h.q - f.center.q + rings;
    const r = h.r - f.center.r + rings;
    if (q < 0 or r < 0 or q >= side or r >= side) return null;
    return @as(usize, @intCast(q)) * side + @as(usize, @intCast(r));
}

/// A height the ground doesn't rise above within `pad` metres of world point
/// `x`, `z`; tight on hex tops and slopes between two cells.
///
/// The ground in a cell's hexagon is its top, or a gap quad or junction that
/// climbs from its rim to its neighbours' (`climb`).
/// @returns {f32} infinity if a cell it needs is out of the field.
pub fn ceiling(f: *const CellField, x: f32, z: f32, pad: f32) f32 {
    const own = Hex.fromWorld(x, z, world.hex_size);
    const to_own = distanceTo(own, x, z);
    var high = f.climb(own, x, z, pad);
    // A point `pad` away may lie in the next cell's hexagon.
    for (own.neighbors()) |h| {
        if (distanceTo(h, x, z) <= to_own + 2 * pad + 1e-3) high = @max(high, f.climb(h, x, z, pad));
    }
    return high;
}

fn distanceTo(h: Hex, x: f32, z: f32) f32 {
    const c = h.toWorld(world.hex_size);
    return std.math.hypot(c[0] - x, c[1] - z);
}

/// A height that the ground touching cell `h` doesn't rise above within
/// `pad` of `x`, `z`. A gap quad climbs evenly along the line between the
/// two centres, from one rim to the other. On a junction each neighbour
/// weighs at most as much as it would on its quad, that far along its line.
/// So the climbs towards all higher neighbours add up to a bound, and so
/// does the highest of them.
fn climb(f: *const CellField, h: Hex, x: f32, z: f32, pad: f32) f32 {
    const inf = std.math.inf(f32);
    const cell = f.get(h) orelse return inf;
    const c = h.toWorld(world.hex_size);
    const apart = Hex.sqrt_3 * world.hex_size;
    var sum = cell.height;
    var highest = cell.height;
    for (h.neighbors()) |nb| {
        const n = nb.toWorld(world.hex_size);
        const along = ((x - c[0]) * (n[0] - c[0]) + (z - c[1]) * (n[1] - c[1])) / apart + pad;
        const past_rim = along - apothem * cell.radius;
        if (past_rim <= 0) continue;
        const other = f.get(nb) orelse return inf;
        if (other.height <= cell.height) continue;
        const gap = apart - apothem * (cell.radius + other.radius);
        sum += (other.height - cell.height) * @min(1, past_rim / gap);
        highest = @max(highest, other.height);
    }
    return @min(sum, highest);
}

const apothem = Hex.half_sqrt_3;

const testing = std.testing;
const Terrain = @import("Terrain.zig");
const test_data = @import("test_data.zig");

test "it holds the chunk's own cells and every cell within its rings" {
    const f: CellField = try .init(.zero, test_data.cells_round_bytes);
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    for (chunk.cells) |c| {
        try testing.expectEqual(c.height, f.get(c.hex()).?.height);
        try testing.expectEqual(c.radius, f.get(c.hex()).?.radius);
    }
    var buf: [Hex.rangeCount(rings)]Hex = undefined;
    for (Hex.spiral(.zero, rings, &buf)) |h| try testing.expect(f.get(h) != null);
    try testing.expectEqual(null, f.get(.{ .q = rings + 1, .r = 0 }));
    try testing.expectError(error.BadCells, init(.zero, test_data.cells_round_bytes[0..15]));
}

test "ceiling: never below the real ground, near or right under" {
    const f: CellField = try .init(.zero, test_data.cells_round_bytes);
    var t: Terrain = .init(testing.allocator, world.chunk_radius, world.hex_size);
    defer t.deinit();
    try t.insert(try Chunk.parse(test_data.chunk_bytes));
    var met: usize = 0;
    var over: f32 = 0;
    var x: f32 = -45;
    while (x < 45) : (x += 0.61) {
        var z: f32 = -45;
        while (z < 45) : (z += 0.57) {
            const ground = t.heightAt(x, z) orelse continue;
            met += 1;
            const bound = f.ceiling(x, z, 0);
            try testing.expect(bound >= ground - 1e-3);
            over += bound - ground;
            try testing.expect(f.ceiling(x + 0.3, z - 0.4, 0.5) >= ground - 1e-3);
        }
    }
    try testing.expect(met > 5000);
    // And not far above it: the fixture's cells differ by up to 11 m.
    try testing.expect(over / @as(f32, @floatFromInt(met)) < 0.3);
}
