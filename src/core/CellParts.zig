//! An own cell's six parts (`Part`) on the ground as generated, for props that
//! a dig may take away but never add or move: each corner on a dug cell is back
//! at the height it had before its first dig. Also seen from above, to
//! draw spots by.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const Hex = @import("Hex.zig");
const Part = @import("Part.zig");
const Rng = @import("geom").Rng;
const Vec3 = @import("geom").Vec3;
const CellParts = @This();

cell: Hex,
parts: [Part.per_cell]Part,
/// The same seen from above, every corner at height 0.
plans: [Part.per_cell]Part,
/// Running plan areas: entry `k` is the area of parts `0..k`.
areas: [Part.per_cell]f32,

/// @param i {usize} the cell's place in `chunk.cells`.
/// @param edits {anytype} has `fn original(Hex) ?f32` (`Edits`).
pub fn of(hex_size: f32, chunk: Chunk, i: usize, edits: anytype) CellParts {
    const tris = chunk.cellTris(i);
    var c: CellParts = .{ .cell = chunk.cells[i].hex(), .parts = undefined, .plans = undefined, .areas = undefined };
    var total: f32 = 0;
    for (&c.parts, &c.plans, &c.areas, 0..) |*p, *flat, *a, k| {
        p.* = .of(tris, @intCast(k));
        for (p.corners[0..p.n]) |*corner| {
            if (edits.original(Hex.fromWorld(corner.x, corner.z, hex_size))) |h| corner.y = h;
        }
        flat.* = p.*;
        for (flat.corners[0..flat.n]) |*corner| corner.y = 0;
        total += flat.area();
        a.* = total;
    }
    return c;
}

/// Draws a spot anywhere on the cell, every square metre seen from above alike.
/// @returns the part it lies on, and the spot, at height 0.
pub fn spot(c: *const CellParts, rng: *Rng) struct { u8, Vec3 } {
    const pick = rng.unit() * c.areas[Part.per_cell - 1];
    const k: u8 = for (c.areas, 0..) |a, k| {
        if (pick < a) break @intCast(k);
    } else Part.per_cell - 1;
    return .{ k, c.plans[k].uniformAt(c.plans[k].fan(), rng.unit(), rng.unit(), rng.unit()) };
}

/// The part under world point `x`, `z`, or null if it is not on this cell.
pub fn partAt(c: *const CellParts, x: f32, z: f32) ?u8 {
    for (&c.plans, 0..) |*p, k| {
        const edges = p.inward(.up);
        if (p.insideBy(&edges, .{ .x = x, .y = 0, .z = z }, 0)) return @intCast(k);
    }
    return null;
}

/// A spot of ground: the cell and its part it is on, its height as generated.
pub const Ground = struct { cell: Hex, part: u8, at: Vec3, slope: f32 };

/// The chunk's own ground under `xz`, or null where it is another's, or nobody's:
/// the seams between chunks.
/// @param edits {anytype} has `fn original(Hex) ?f32` (`Edits`).
pub fn groundAt(hex_size: f32, chunk: Chunk, edits: anytype, xz: [2]f32) ?Ground {
    // A gap belongs to one of the cells it lies between.
    const home = Hex.fromWorld(xz[0], xz[1], hex_size);
    for ([_]Hex{home} ++ home.neighbors()) |cell| {
        const i = chunk.cellIndex(cell) orelse continue;
        const c: CellParts = .of(hex_size, chunk, i, edits);
        const k = c.partAt(xz[0], xz[1]) orelse continue;
        const n = c.parts[k].normal();
        return .{ .cell = cell, .part = k, .at = .{ .x = xz[0], .y = c.parts[k].heightAt(n, xz[0], xz[1]), .z = xz[1] }, .slope = Part.tanSlope(n) };
    }
    return null;
}

const testing = std.testing;
const test_data = @import("test_data.zig");
const world = @import("world.zig");

test "partAt finds the part a spot was drawn on, and nothing off the cell" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var rng: Rng = .init(3, .{ 0, 0 }, 0);
    for (0..chunk.cells.len) |i| {
        const c: CellParts = .of(world.hex_size, chunk, i, test_data.NoEdits{});
        for (0..20) |_| {
            const k, const at = c.spot(&rng);
            try testing.expectEqual(k, c.partAt(at.x, at.z).?);
        }
        const xz = c.cell.toWorld(world.hex_size);
        try testing.expectEqual(null, c.partAt(xz[0] + 3 * world.hex_size, xz[1]));
    }
}
