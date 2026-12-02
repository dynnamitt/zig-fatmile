//! Props' renderable triangles (stones, `stone_mesh`; shrooms,
//! `shroom_mesh`) as flat vertex arrays ready for a GPU upload, lit like the
//! terrain (`ChunkMesh.Style`). Each vertex also carries its prop's centre,
//! so a shader can show each prop whole at exactly one level by its own
//! distance: `near` within `near_distance`, `far` from there out to
//! `far_distance`. A small prop also stops showing at `cull_per_metre` × its
//! size, carried in its vertices' alpha byte (`Writer.prop`). `Writer`
//! fills one.
const std = @import("std");
const ChunkMesh = @import("ChunkMesh.zig");
const Vec3 = @import("vec.zig").Vec3;
const Aabb = @import("Aabb.zig");
const palette = @import("palette.zig");
const sky = @import("sky.zig");
const PropMesh = @This();

/// Level of detail: how many rings a prop is drawn with.
pub const Lod = enum { near, far };

/// Props nearer the eye than this (horizontally, in metres) are drawn at
/// `near`; the rest at `far`, out to `far_distance`.
pub const near_distance: f32 = 20;
/// Past this no prop is drawn: the fog has wholly covered it.
pub const far_distance: f32 = sky.fog_end;
/// A chunk keeps a mesh it needs only within some distance until it is this
/// much farther, so walking along the boundary doesn't rebuild it every frame.
pub const hysteresis: f32 = 8;
/// A small prop shows out to this many metres per metre of its size: past
/// that it's a few pixels across. Its size rides in its vertices' alpha byte,
/// as a fraction of `max_size` (`Writer.prop`); 0xFF means shown to `far_distance`.
pub const cull_per_metre: f32 = 250;
pub const max_size: f32 = 1;

/// Whether a chunk whose props lie in `box` needs a mesh shown only within
/// `distance` for an eye at `x`, `z`: when any of its props may be that near.
/// @param has {bool} whether it has the mesh now; it keeps it a little longer.
pub fn wanted(box: Aabb, x: f32, z: f32, distance: f32, has: bool) bool {
    return box.distanceXz(x, z) < distance + if (has) hysteresis else 0;
}

/// 3 floats per vertex.
positions: []f32,
/// RGBA bytes per vertex; the alpha byte is its prop's size (`Writer.prop`).
colors: []u8,
/// 2 floats per vertex (a GPU texcoord): its prop's centre, x and z.
centers: []f32,

pub fn vertexCount(m: PropMesh) usize {
    return m.positions.len / 3;
}

/// The box round every vertex, for culling.
pub fn bounds(m: PropMesh) Aabb {
    return .ofPositions(m.positions);
}

/// Tri `t`'s corners.
pub fn triangle(m: PropMesh, t: usize) [3]Vec3 {
    const p = m.positions[t * 9 ..][0..9];
    return .{ .{ .x = p[0], .y = p[1], .z = p[2] }, .{ .x = p[3], .y = p[4], .z = p[5] }, .{ .x = p[6], .y = p[7], .z = p[8] } };
}

pub fn deinit(m: PropMesh, gpa: std.mem.Allocator) void {
    gpa.free(m.positions);
    gpa.free(m.colors);
    gpa.free(m.centers);
}

/// Writes tris into a mesh of a known size, each lit by its own normal.
pub const Writer = struct {
    mesh: PropMesh,
    style: ChunkMesh.Style,
    /// The prop being written: its centre and how much light it takes.
    center: Vec3 = .zero,
    shade: f32 = 1,
    /// Its size as the alpha byte.
    alpha: u8 = 0xFF,
    /// Tris written.
    n: usize = 0,

    /// A writer for exactly `tris` tris; `finish` checks they all came.
    pub fn init(gpa: std.mem.Allocator, tris: usize, style: ChunkMesh.Style) error{OutOfMemory}!Writer {
        const n = tris * 3;
        const positions = try gpa.alloc(f32, n * 3);
        errdefer gpa.free(positions);
        const colors = try gpa.alloc(u8, n * 4);
        errdefer gpa.free(colors);
        const centers = try gpa.alloc(f32, n * 2);
        return .{ .mesh = .{ .positions = positions, .colors = colors, .centers = centers }, .style = style };
    }

    /// The mesh, once every tri is written; free with `deinit`.
    pub fn finish(w: Writer) PropMesh {
        std.debug.assert(w.n * 3 == w.mesh.vertexCount());
        return w.mesh;
    }

    /// Starts the next prop.
    /// @param size {?f32} its size in metres, so it stops showing past
    ///   `cull_per_metre` × `size`; null shows it out to `far_distance`.
    pub fn prop(w: *Writer, center: Vec3, shade: f32, size: ?f32) void {
        w.center = center;
        w.shade = shade;
        // 0xFE at most: 0xFF is "never culled".
        w.alpha = if (size) |m| @intFromFloat(@round(std.math.clamp(m / max_size, 0, 1) * 0xFE)) else 0xFF;
    }

    /// The six quads from ring `lo` up to ring `hi`, both counter-clockwise
    /// seen from above, facing out.
    pub fn band(w: *Writer, lo: [6]Vec3, hi: [6]Vec3, color: u32) void {
        w.gradient(lo, hi, color, color);
    }

    /// `band`, its colour blending from `lo_color` at ring `lo` to
    /// `hi_color` at ring `hi`.
    pub fn gradient(w: *Writer, lo: [6]Vec3, hi: [6]Vec3, lo_color: u32, hi_color: u32) void {
        for (0..6) |i| {
            const j = (i + 1) % 6;
            w.blend(.{ lo[i], lo[j], hi[j] }, .{ lo_color, lo_color, hi_color });
            w.blend(.{ lo[i], hi[j], hi[i] }, .{ lo_color, hi_color, hi_color });
        }
    }

    /// Six tris from `apex` to each side of `ring` (counter-clockwise seen
    /// from above), facing up, or down if `down`.
    pub fn fan(w: *Writer, apex: Vec3, ring: [6]Vec3, color: u32, down: bool) void {
        for (0..6) |i| {
            const j = (i + 1) % 6;
            w.tri(if (down) .{ apex, ring[j], ring[i] } else .{ apex, ring[i], ring[j] }, color);
        }
    }

    /// One tri, its colour lit by its own normal.
    pub fn tri(w: *Writer, v: [3]Vec3, color: u32) void {
        w.blend(v, @splat(color));
    }

    /// One tri, each vertex's colour lit by the tri's normal; the GPU
    /// blends them across it.
    pub fn blend(w: *Writer, v: [3]Vec3, colors: [3]u32) void {
        const normal = v[1].sub(v[0]).cross(v[2].sub(v[0])).normalize();
        const light = w.style.light(normal) * w.shade;
        for (v, colors, 0..) |p, color, k| {
            const i = w.n * 3 + k;
            w.mesh.positions[i * 3 ..][0..3].* = .{ p.x, p.y, p.z };
            std.mem.writeInt(u32, w.mesh.colors[i * 4 ..][0..4], palette.shade(color, light), .big); // RGBA byte order
            w.mesh.colors[i * 4 + 3] = w.alpha;
            w.mesh.centers[i * 2 ..][0..2].* = .{ w.center.x, w.center.z };
        }
        w.n += 1;
    }
};

const testing = std.testing;

test "when a chunk wants a mesh shown within some distance" {
    const box = Aabb.ofPositions(&.{ 30, 0, 0, 40, 1, 10 });
    try testing.expect(!wanted(box, 0, 0, near_distance, false));
    try testing.expect(wanted(box, 11, 5, near_distance, false)); // 19 m off
    try testing.expect(wanted(box, 5, 5, near_distance, true)); // 25 m: kept
    try testing.expect(!wanted(box, 0, 5, near_distance, true)); // 30 m: let go
    try testing.expect(wanted(box, 0, 5, 40, false));
}

test "a writer lights each tri, tags it with its prop, and fills the mesh exactly" {
    var w: Writer = try .init(testing.allocator, 12, .{});
    w.prop(.{ .x = 2, .y = 0, .z = -1 }, 0.5, null);
    var ring: [6]Vec3 = undefined;
    for (&ring, 0..) |*p, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i));
        p.* = .{ .x = @cos(a), .y = 0, .z = -@sin(a) };
    }
    w.fan(.zero, ring, palette.sand, false);
    w.fan(.zero, ring, palette.sand, true);
    const m = w.finish();
    defer m.deinit(testing.allocator);
    for (0..12) |t| {
        const v = m.triangle(t);
        const n = v[1].sub(v[0]).cross(v[2].sub(v[0]));
        // The first fan faces up (a level face), the second down.
        try testing.expect(if (t < 6) n.y > 0 else n.y < 0);
        try testing.expectEqual(2, m.centers[t * 6]);
        try testing.expectEqual(-1, m.centers[t * 6 + 1]);
    }
    const style: ChunkMesh.Style = .{};
    try testing.expectEqual(palette.shade(palette.sand, style.light(Vec3.up) * 0.5), std.mem.readInt(u32, m.colors[0..4], .big));
}

test "a prop's size rides in the alpha byte, clamped below 0xFF, which null takes" {
    var w: Writer = try .init(testing.allocator, 0, .{});
    defer w.finish().deinit(testing.allocator);
    w.prop(.zero, 1, null);
    try testing.expectEqual(0xFF, w.alpha);
    w.prop(.zero, 1, max_size * 3);
    try testing.expectEqual(0xFE, w.alpha);
    w.prop(.zero, 1, max_size / 2);
    try testing.expectEqual(0x7F, w.alpha);
    w.prop(.zero, 1, 0);
    try testing.expectEqual(0, w.alpha);
}
