//! Shrooms' meshes (`PropMesh`): the library's tris (`shroom.mesh`), and which
//! of a chunk's shrooms each mesh holds:
//!
//! - `near` and `far`: every shroom but the infants, at that level.
//! - `infants`: the infants alone, at the far level (their only one), shown
//!   only within `infant_distance`: past that they're tiny, and there are many.
const std = @import("std");
const shroom = @import("shroom");
const Shroom = @import("Shroom.zig");
const ChunkMesh = @import("ChunkMesh.zig");
const PropMesh = @import("PropMesh.zig");
const Aabb = @import("Aabb.zig");
const Species = shroom.Species;
const mesh = shroom.mesh;

pub const Which = enum {
    near,
    far,
    infants,

    /// Whether `s` belongs in this mesh.
    pub fn holds(w: Which, s: Shroom) bool {
        return s.isObstacle() == (w != .infants);
    }

    /// The mesh that draws `s` up close.
    pub fn closeUp(s: Shroom) Which {
        return if (s.isObstacle()) .near else .infants;
    }

    /// The level its shrooms are drawn at.
    pub fn lod(w: Which) PropMesh.Lod {
        return if (w == .near) .near else .far;
    }
};

/// Infants farther from the eye than this (horizontally, in metres) aren't
/// drawn: where the size cull (`PropMesh.cull_per_metre`) ends the biggest.
pub const infant_distance: f32 = PropMesh.cull_per_metre * Species.of(.steinsopp).look(.infant).cap_reach[1];

/// Tris per shroom at level `lod`.
pub const tris = mesh.tris;

/// The box round every vertex of the shrooms in `shrooms` that `which`
/// holds, at either level, for culling: built before a mesh is, so a chunk
/// knows whether it wants one. Empty if it holds none.
pub fn bounds(shrooms: []const Shroom, which: Which) Aabb {
    var b: Aabb = .empty;
    for (shrooms) |s| {
        if (!which.holds(s)) continue;
        const r = s.reach();
        b = b.include(.{ .x = s.center.x - r, .y = mesh.baseY(s.form, s.center.y, s.sink), .z = s.center.z - r });
        b = b.include(.{ .x = s.center.x + r, .y = s.topY(), .z = s.center.z + r });
    }
    return b;
}

/// The mesh of the shrooms in `shrooms` that `which` holds, every tri wound
/// counter-clockwise seen from outside the shroom.
/// @param style {ChunkMesh.Style} the sun and ambient light.
/// @returns {PropMesh} free with `deinit`.
pub fn build(gpa: std.mem.Allocator, shrooms: []const Shroom, which: Which, style: ChunkMesh.Style) error{OutOfMemory}!PropMesh {
    var n: usize = 0;
    for (shrooms) |s| n += @intFromBool(which.holds(s));
    var w: PropMesh.Writer = try .init(gpa, n * tris(which.lod()), style);
    for (shrooms) |s| {
        if (!which.holds(s)) continue;
        // Infants are culled by size, like stones; obstacles show to the fog.
        w.prop(s.center, s.form.shade, if (s.isObstacle()) null else s.form.cap_reach);
        mesh.write(&w, s.form, s.center, s.sink, style.groundUnder(s), which.lod());
    }
    return w.finish();
}

const testing = std.testing;
const color = @import("geom").color;
const palette = @import("palette.zig");
const Vec3 = @import("geom").Vec3;

fn testShroom(age: Species.Age, center: Vec3, sink: f32) Shroom {
    // A slightly irregular stem, counter-clockwise seen from above.
    const r = [6]f32{ 1, 0.93, 0.97, 1, 0.9, 0.95 };
    var stem: [6]Vec3 = undefined;
    for (&stem, r, 0..) |*o, k, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i)) + 0.05 * k;
        o.* = .{ .x = @cos(a) * k * 0.4, .y = 0, .z = -@sin(a) * k * 0.4 };
    }
    var form: shroom.Form = .forTest(age, 0.4, 1.2, 1.2, 1.6);
    form.stem = stem;
    form.cap_turn = 0.3;
    form.shade = 0.95;
    return .{ .form = form, .cell = .zero, .part = 0, .center = center, .sink = sink };
}

test "each mesh's tri count; every tri faces out of the shroom; the box holds them all" {
    const shrooms = [_]Shroom{
        testShroom(.adult, .{ .x = 2, .y = 1, .z = -3 }, 0),
        testShroom(.infant, .zero, 0),
        testShroom(.ancient, .{ .x = -5, .y = 2, .z = 1 }, 0.2),
        testShroom(.youth, .{ .x = 9, .y = 0, .z = 0 }, 0.05),
    };
    for ([_]Which{ .near, .far, .infants }) |which| {
        const box = bounds(&shrooms, which);
        const m = try build(testing.allocator, &shrooms, which, .{});
        defer m.deinit(testing.allocator);
        const per = tris(which.lod());
        const held: usize = if (which == .infants) 1 else 3;
        try testing.expectEqual(held * per * 3, m.vertexCount());
        for (0..m.vertexCount() / 3) |t| {
            const v = m.triangle(t);
            for (v) |q| {
                try testing.expect(q.x >= box.min.x and q.x <= box.max.x and q.y >= box.min.y and q.y <= box.max.y and q.z >= box.min.z and q.z <= box.max.z);
            }
            const center: Vec3 = .{ .x = m.centers[t * 6], .y = 0, .z = m.centers[t * 6 + 1] };
            var s: ?Shroom = null;
            for (shrooms) |x| if (x.center.x == center.x and x.center.z == center.z) {
                s = x;
            };
            try testing.expect(which.holds(s.?));
            const n = v[1].sub(v[0]).cross(v[2].sub(v[0]));
            const apex = for (v) |q| {
                if (@abs(q.x - center.x) < 1e-5 and @abs(q.z - center.z) < 1e-5) break q;
            } else null;
            if (apex) |a| {
                // A fan: the top faces up, the pore disc down.
                try testing.expect(if (a.y == s.?.topY()) n.y > 0 else n.y < 0);
            } else {
                // A band faces away from the axis.
                const mid = v[0].add(v[1]).add(v[2]).scale(1.0 / 3.0).sub(s.?.center);
                try testing.expect(n.x * mid.x + n.z * mid.z > 0);
            }
        }
    }
}

test "the base sinks with the slope; the box reaches the cap's corners and top" {
    const s = testShroom(.ancient, .{ .x = 1, .y = 2, .z = 3 }, 0.3);
    const b = bounds(&.{s}, .far);
    try testing.expect(bounds(&.{s}, .infants).isEmpty());
    try testing.expectApproxEqAbs(mesh.baseY(s.form, 2, 0.3), b.min.y, 1e-6);
    try testing.expectEqual(s.topY(), b.max.y);
    try testing.expectApproxEqAbs(1 - 1.2, b.min.x, 1e-6);
    try testing.expectApproxEqAbs(3 + 1.2, b.max.z, 1e-6);
}

test "the stem's foot fades from the ground's colour, lightened, to the stem's; the cap takes the tone" {
    const style: ChunkMesh.Style = .{};
    const sp = Species.of(.steinsopp);
    var s = testShroom(.adult, .{ .x = 0, .y = 8, .z = 0 }, 0);
    s.form.tone = 0.8;
    for ([_]PropMesh.Lod{ .near, .far }) |lod| {
        const m = try build(testing.allocator, &.{s}, if (lod == .near) .near else .far, style);
        defer m.deinit(testing.allocator);
        // The first tri: base, base, foot; its normal lights all three alike.
        const v = m.triangle(0);
        const light = lightOf(style, v) * s.form.shade;
        const ground = color.scale(style.groundUnder(s), sp.foot_light);
        try testing.expectEqual(color.shade(ground, light), std.mem.readInt(u32, m.colors[0..4], .big));
        try testing.expectEqual(color.shade(sp.stem, light), std.mem.readInt(u32, m.colors[8..12], .big));
        try testing.expectApproxEqAbs(s.center.y + sp.foot_at * s.form.underside, v[2].y, 1e-5);
        try testing.expect(color.luma(ground) > color.luma(style.groundUnder(s)));
        // The last tri is the top fan's: the toned cap colour.
        const last = m.vertexCount() - 1;
        const cap = color.scale(sp.look(.adult).colors.cap, 0.8);
        const top_light = lightOf(style, m.triangle(last / 3)) * s.form.shade;
        try testing.expectEqual(color.shade(cap, top_light), std.mem.readInt(u32, m.colors[last * 4 ..][0..4], .big));
    }
}

fn lightOf(style: ChunkMesh.Style, v: [3]Vec3) f32 {
    return style.light(v[1].sub(v[0]).cross(v[2].sub(v[0])).normalize());
}
