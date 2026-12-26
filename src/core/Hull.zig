//! One prop's inverted hull, for an outline round it: its mesh with a normal
//! at every corner, shared by all the faces that meet there, so pushing each
//! vertex out along its normal grows the mesh without splitting it at the
//! edges. Drawn in one colour with only the faces turned away from the eye,
//! it shows as a rim round the prop. `render/outline.zig` does both, so the
//! rim keeps its width on screen.
const std = @import("std");
const props = @import("props.zig");
const Shroom = @import("Shroom.zig");
const Stone = @import("Stone.zig");
const Vec3 = @import("geom").Vec3;
const shroom_mesh = @import("shroom_mesh.zig");
const stone_mesh = @import("stone_mesh.zig");
const Hull = @This();

/// Tris of the floor a stone's hull gets, a fan from its first corner.
const floor_tris = 4;
/// How far that floor lies above the stone's base, in metres, so its rim
/// shows on the ground instead of fighting it for depth.
const floor_lift: f32 = 0.015;
/// Corners nearer than this, in metres, are one corner.
const weld: f32 = 1e-4;

/// One per vertex, 3 vertices per tri.
positions: []Vec3,
/// Unit length, one per vertex.
normals: []Vec3,

/// The hull of `prop`, at the level of detail it's drawn with up close.
/// @param prop {Stone|Shroom} the prop. A stone has no underside, so its
///   hull gets a floor, which rims it along the ground; a shroom's foot
///   sinks into the ground and gets none.
/// @returns {Hull} free with `deinit`.
pub fn of(gpa: std.mem.Allocator, prop: anytype) error{OutOfMemory}!Hull {
    const T = @TypeOf(prop);
    const mesh = try props.nearMesh(gpa, prop, .{}); // its colours aren't used
    defer mesh.deinit(gpa);
    const sides = mesh.vertexCount();
    const n = sides + if (T == Stone) floor_tris * 3 else 0;
    const positions = try gpa.alloc(Vec3, n);
    errdefer gpa.free(positions);
    const normals = try gpa.alloc(Vec3, n);
    for (0..sides / 3) |t| positions[t * 3 ..][0..3].* = mesh.triangle(t);
    if (T == Stone) {
        const base = prop.form.ring(prop.center, .base);
        // Facing down, so it's drawn when seen from above.
        for (0..floor_tris) |k| positions[sides + k * 3 ..][0..3].* = .{ base[0], base[k + 2], base[k + 1] };
    }
    smooth(positions, normals);
    if (T == Stone) for (positions[sides..]) |*p| {
        p.* = p.add(prop.form.up.scale(floor_lift));
    };
    return .{ .positions = positions, .normals = normals };
}

pub fn deinit(h: Hull, gpa: std.mem.Allocator) void {
    gpa.free(h.positions);
    gpa.free(h.normals);
}

/// Each vertex's normal: its corner's faces' normals, each weighted by the
/// face's angle there, so how a flat face is cut into tris doesn't matter.
/// Compares every pair of vertices: for one prop (288 at most), not a chunk.
fn smooth(positions: []const Vec3, normals: []Vec3) void {
    for (positions, normals) |p, *normal| {
        var sum = Vec3.zero;
        for (positions, 0..) |q, i| {
            const d = q.sub(p);
            if (d.dot(d) > weld * weld) continue;
            const tri = positions[i - i % 3 ..][0..3];
            const a = tri[(i + 1) % 3].sub(q).normalize();
            const b = tri[(i + 2) % 3].sub(q).normalize();
            const angle = std.math.acos(std.math.clamp(a.dot(b), -1, 1));
            sum = sum.add(a.cross(b).normalize().scale(angle));
        }
        normal.* = sum.normalize();
    }
}

const testing = std.testing;

/// Every normal is unit length and points out of each face at its corner,
/// and vertices at one corner share it.
fn expectGrows(h: Hull) !void {
    for (h.positions, h.normals, 0..) |p, n, i| {
        try testing.expectApproxEqAbs(1, n.length(), 1e-4);
        const tri = h.positions[i - i % 3 ..][0..3];
        const face = tri[1].sub(tri[0]).cross(tri[2].sub(tri[0])).normalize();
        try testing.expect(n.dot(face) > 0);
        for (h.positions, h.normals) |q, m| {
            if (q.sub(p).length() < weld / 2) try testing.expect(m.sub(n).length() < 1e-3);
        }
    }
}

test "a stone's hull: its near mesh and a floor just over its base, grown out everywhere" {
    const s = Stone.forTest(.{ .x = 3, .y = 1, .z = -2 }, 0.5, 0.4);
    const h = try of(testing.allocator, s);
    defer h.deinit(testing.allocator);
    const sides = stone_mesh.tris(.near) * 3;
    try testing.expectEqual(sides + floor_tris * 3, h.positions.len);
    try expectGrows(h);
    for (h.positions[sides..], h.normals[sides..]) |p, n| {
        try testing.expectApproxEqAbs(1 + floor_lift, p.y, 1e-5);
        // Out past the base, so the floor shows round it.
        const out = p.sub(s.center);
        try testing.expect(n.x * out.x + n.z * out.z > 0);
    }
}

test "a shroom's hull: its near mesh, an infant's its only one" {
    const cases = [_]struct { Shroom, usize }{
        .{ Shroom.forTest(.adult, 1, 2, 0.4, 1.2, 1.2, 1.6), shroom_mesh.tris(.near) },
        .{ Shroom.forTest(.infant, 0, 0, 0.05, 0.1, 0.1, 0.2), shroom_mesh.tris(.far) },
    };
    for (cases) |c| {
        const h = try of(testing.allocator, c[0]);
        defer h.deinit(testing.allocator);
        try testing.expectEqual(c[1] * 3, h.positions.len);
        try expectGrows(h);
    }
}
