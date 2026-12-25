//! One part of a cell's ground, from its `Chunk.tri_sequence`: its hex top,
//! one of its 3 gap quads or one of its 2 junction tris. Each is a flat
//! convex polygon, its corners counter-clockwise seen from above. A gap
//! quad is flat because its two long sides are facing sides of two level
//! hex tops, which are parallel. Scenery is placed per part (`stones`), so
//! it depends on a part's outline, never on how many tris it is cut into.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const Hex = @import("Hex.zig");
const Vec3 = @import("vec.zig").Vec3;
const Part = @This();

/// Parts in a cell's `tri_sequence`: its hex top, 3 gap quads, 2 junctions.
pub const per_cell = 6;

corners: [6]Vec3,
/// Corners in use: 6, 4 or 3.
n: u8,

pub const Kind = enum { top, quad, junction };

/// What part `index` of a cell is: 0 its top, 1–3 its gap quads, 4–5 its junctions.
pub fn kind(index: u8) Kind {
    return switch (index) {
        0 => .top,
        1...3 => .quad,
        else => .junction,
    };
}

/// The cells part `index` touches besides its own, as offsets from it: the one
/// across a gap quad, the two round a junction. Fixed by apicult's `tri_sequence`.
pub fn neighbours(index: u8) []const Hex {
    return switch (index) {
        0 => &.{},
        1 => &.{.{ .q = 1, .r = 0 }},
        2 => &.{.{ .q = -1, .r = 1 }},
        3 => &.{.{ .q = 0, .r = -1 }},
        4 => &.{ .{ .q = 1, .r = -1 }, .{ .q = 1, .r = 0 } },
        5 => &.{ .{ .q = 0, .r = 1 }, .{ .q = 1, .r = 0 } },
        else => unreachable,
    };
}

/// Part `index` (below `per_cell`) of a cell's `tri_sequence` `tris`.
pub fn of(tris: []align(1) const Chunk.Tri, index: u8) Part {
    std.debug.assert(tris.len == Chunk.tri_sequence and index < per_cell);
    var p: Part = .{ .corners = undefined, .n = undefined };
    switch (kind(index)) {
        .top => {
            p.n = 6;
            p.corners = Chunk.faceRim(tris);
        },
        .quad => {
            p.n = 4;
            p.corners[0..4].* = Chunk.quadCorners(tris[Chunk.face_tris + 2 * @as(usize, index - 1) ..][0..2].*);
        },
        .junction => {
            const t = tris[Chunk.face_tris + Chunk.quad_tris + @as(usize, index - 4)];
            p.n = 3;
            p.corners[0..3].* = .{ t.a, t.b, t.c };
        },
    }
    if (p.areaVector().y < 0) std.mem.reverse(Vec3, p.corners[0..p.n]);
    return p;
}

pub fn slice(p: *const Part) []const Vec3 {
    return p.corners[0..p.n];
}

/// Its unit normal, pointing up.
pub fn normal(p: *const Part) Vec3 {
    return p.areaVector().normalize();
}

pub fn area(p: *const Part) f32 {
    return p.areaVector().length() / 2;
}

/// The centre of its area.
pub fn centroid(p: *const Part) Vec3 {
    const c = p.slice();
    var sum = Vec3.zero;
    var twice: f32 = 0;
    for (1..c.len - 1) |i| {
        const a = p.fanCross(i).length();
        sum = sum.add(c[0].add(c[i]).add(c[i + 1]).scale(a / 3));
        twice += a;
    }
    return sum.scale(1 / twice);
}

/// The running areas of its fan from corner 0: entry `i` is the area of
/// its first `i + 1` tris; the last is the part's.
pub fn fan(p: *const Part) [4]f32 {
    var out: [4]f32 = undefined;
    var running: f32 = 0;
    for (1..p.n - 1) |i| {
        running += p.fanCross(i).length() / 2;
        out[i - 1] = running;
    }
    return out;
}

/// A point uniform over the part, from three uniform draws in `0..1`: the
/// first picks a tri of its `fan`, the other two a point in it.
pub fn uniformAt(p: *const Part, fan_areas: [4]f32, pick: f32, du: f32, dv: f32) Vec3 {
    const c = p.slice();
    const running = fan_areas[0 .. c.len - 2];
    const at = pick * running[running.len - 1];
    const i = for (running, 0..) |f, i| {
        if (at < f) break i;
    } else running.len - 1;
    // Fold the unit square's far half back into the tri.
    const u, const v = if (du + dv > 1) .{ 1 - du, 1 - dv } else .{ du, dv };
    return c[0].add(c[i + 1].sub(c[0]).scale(u)).add(c[i + 2].sub(c[0]).scale(v));
}

/// Each edge's unit normal into the part, in its plane; edge `i` runs from
/// corner `i` to the next.
/// @param up {Vec3} the part's `normal`.
pub fn inward(p: *const Part, up: Vec3) [6]Vec3 {
    const c = p.slice();
    var out: [6]Vec3 = undefined;
    for (c, 0..) |a, i| out[i] = up.cross(c[(i + 1) % c.len].sub(a)).normalize();
    return out;
}

pub fn perimeter(p: *const Part) f32 {
    const c = p.slice();
    var sum: f32 = 0;
    for (c, 0..) |a, i| sum += c[(i + 1) % c.len].sub(a).length();
    return sum;
}

/// Whether `point`, in the part's plane, lies at least `d` inside every edge.
/// @param edges {[6]Vec3} its `inward` normals.
pub fn insideBy(p: *const Part, edges: *const [6]Vec3, point: Vec3, d: f32) bool {
    for (p.slice(), edges[0..p.n]) |a, n| {
        if (point.sub(a).dot(n) < d) return false;
    }
    return true;
}

/// Whether the part touches a cell `edited` names. A part touches the cell
/// each of its corners lies in: a top's corners lie in its own cell, since
/// a cell's top is smaller than its hexagon (apicult's `max_radius_ratio` < 1).
/// @param edited {anytype} has `fn edited(Hex) bool` (`Edits`).
pub fn touchesEdit(p: *const Part, hex_size: f32, edited: anytype) bool {
    for (p.slice()) |v| {
        if (edited.edited(Hex.fromWorld(v.x, v.z, hex_size))) return true;
    }
    return false;
}

/// Whether a dig of `cell` touches the part: `touchesEdit` with `cell` the
/// only edit. The rule a dig clears stones and shrooms by.
pub fn touchesCell(p: *const Part, hex_size: f32, cell: Hex) bool {
    return p.touchesEdit(hex_size, struct {
        cell: Hex,
        pub fn edited(o: @This(), h: Hex) bool {
            return h.eql(o.cell);
        }
    }{ .cell = cell });
}

/// Along the part's normal, twice its area (Newell's method).
fn areaVector(p: *const Part) Vec3 {
    var sum = Vec3.zero;
    for (1..p.n - 1) |i| sum = sum.add(p.fanCross(i));
    return sum;
}

/// Tri `i` of the fan from corner 0, as a cross product: along its normal,
/// twice its area.
fn fanCross(p: *const Part, i: usize) Vec3 {
    const c = p.corners;
    return c[i].sub(c[0]).cross(c[i + 1].sub(c[0]));
}

const testing = std.testing;
const world = @import("world.zig");
const test_data = @import("test_data.zig");

fn triArea(t: Chunk.Tri) f32 {
    return t.b.sub(t.a).cross(t.c.sub(t.a)).length() / 2;
}

test "parts: flat convex polygons, counter-clockwise, that tile a cell's tris" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    for (0..chunk.cells.len) |i| {
        const tris = chunk.cellTris(i);
        var tri_area: f32 = 0;
        for (tris) |t| tri_area += triArea(t);
        var part_area: f32 = 0;
        for (0..per_cell) |k| {
            const p: Part = .of(tris, @intCast(k));
            try testing.expect(p.areaVector().y > 0);
            part_area += p.area();
            try testing.expectApproxEqAbs(p.area(), p.fan()[p.n - 3], 1e-4);
            const n = p.normal();
            const c = p.slice();
            for (c, 0..) |a, j| {
                try testing.expectApproxEqAbs(0, a.sub(c[0]).dot(n), 1e-3);
                const b = c[(j + 1) % c.len];
                const d = c[(j + 2) % c.len];
                try testing.expect(b.sub(a).cross(d.sub(b)).dot(n) > 0);
            }
            // The centroid and uniform points lie inside it.
            const edges = p.inward(n);
            try testing.expect(p.insideBy(&edges, p.centroid(), 0));
            try testing.expect(p.insideBy(&edges, p.uniformAt(p.fan(), 0.9, 0.3, 0.6), -1e-4));
        }
        try testing.expectApproxEqRel(tri_area, part_area, 1e-4);
    }
}

test "neighbours: a part's corners lie in its own cell and those, all of them" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    for (chunk.cells, 0..) |cell, i| for (0..per_cell) |k| {
        const p: Part = .of(chunk.cellTris(i), @intCast(k));
        const others = neighbours(@intCast(k));
        var found: [2]bool = @splat(false);
        for (p.slice()) |v| {
            const h: Hex = .fromWorld(v.x, v.z, world.hex_size);
            if (h.eql(cell.hex())) continue;
            const at = h.add(cell.hex().scale(-1));
            found[Hex.indexOf(others, at) orelse return error.NotListed] = true;
        }
        for (found[0..others.len]) |f| try testing.expect(f);
    };
}
