//! Stones' renderable triangles at one level of detail, as flat vertex
//! arrays ready for a GPU upload, lit like the terrain (`ChunkMesh.Style`).
//! Each vertex also carries its stone's centre, so a shader can show each
//! stone at exactly one level by its own distance (`showsNear`).
//!
//! - `near`: base → wall → top: the near-vertical wall, the inset bevel ring
//!   and the flat top. 28 tris a stone.
//! - `far`: base straight to the top. 16 tris a stone.
//!
//! The base rests on the terrain, so it has no underside.
const std = @import("std");
const Stone = @import("Stone.zig");
const ChunkMesh = @import("ChunkMesh.zig");
const Vec3 = @import("vec.zig").Vec3;
const Aabb = @import("Aabb.zig");
const palette = @import("palette.zig");
const sky = @import("sky.zig");
const StoneMesh = @This();

pub const Lod = enum {
    near,
    far,

    /// Tris per stone at this level.
    pub fn tris(l: Lod) usize {
        return switch (l) {
            .near => 2 * 6 * 2 + top_tris,
            .far => 6 * 2 + top_tris,
        };
    }
};

/// A hexagonal top as a fan from its first corner.
const top_tris = 4;

/// Stones nearer the eye than this (horizontally, in metres) are drawn at
/// `near`; the rest at `far`, out to `far_distance`.
pub const near_distance: f32 = 20;
/// Past this no stone is drawn: the fog has wholly covered it.
pub const far_distance: f32 = sky.fog_end;
/// A chunk keeps its near mesh until it is this much farther than
/// `near_distance`, so walking along the boundary doesn't rebuild it every frame.
pub const near_hysteresis: f32 = 8;

/// Whether a chunk whose stones lie in `box` needs a near mesh for an eye
/// at `x`, `z`: when any of its stones may be within `near_distance`.
/// @param has {bool} whether it has one now; it keeps it a little longer.
pub fn wantsNear(box: Aabb, x: f32, z: f32, has: bool) bool {
    const d = box.distanceXz(x, z);
    return d < near_distance + if (has) near_hysteresis else 0;
}

/// Which level a stone at horizontal distance `d` from the eye is drawn at,
/// or null past `far_distance`. The stone shader applies the same rule.
pub fn showsNear(d: f32) ?Lod {
    if (d < near_distance) return .near;
    if (d < far_distance) return .far;
    return null;
}

/// 3 floats per vertex.
positions: []f32,
/// RGBA bytes per vertex.
colors: []u8,
/// 2 floats per vertex (a GPU texcoord): its stone's centre, x and z.
centers: []f32,

pub fn vertexCount(m: StoneMesh) usize {
    return m.positions.len / 3;
}

/// The box round every vertex, for culling.
pub fn bounds(m: StoneMesh) Aabb {
    return .ofPositions(m.positions);
}

pub fn deinit(m: StoneMesh, gpa: std.mem.Allocator) void {
    gpa.free(m.positions);
    gpa.free(m.colors);
    gpa.free(m.centers);
}

/// The mesh of `stones` at level `lod`, every tri wound counter-clockwise
/// seen from outside the stone.
/// @param style {ChunkMesh.Style} the sun and ambient light.
/// @returns {StoneMesh} free with `deinit`.
pub fn build(gpa: std.mem.Allocator, stones: []const Stone, lod: Lod, style: ChunkMesh.Style) error{OutOfMemory}!StoneMesh {
    const n = stones.len * lod.tris() * 3;
    const positions = try gpa.alloc(f32, n * 3);
    errdefer gpa.free(positions);
    const colors = try gpa.alloc(u8, n * 4);
    errdefer gpa.free(colors);
    const centers = try gpa.alloc(f32, n * 2);
    var w: Writer = .{ .mesh = .{ .positions = positions, .colors = colors, .centers = centers }, .style = style };
    for (stones) |s| {
        w.stone = s;
        const base = s.ring(.base);
        const top = s.ring(.top);
        switch (lod) {
            .near => {
                const wall = s.ring(.wall);
                w.band(base, wall, palette.stone_side);
                w.band(wall, top, palette.stone_bevel);
            },
            .far => w.band(base, top, palette.stone_side),
        }
        for (1..1 + top_tris) |k| w.tri(.{ top[0], top[k], top[k + 1] }, palette.stone_top);
    }
    std.debug.assert(w.n * 3 == n);
    return w.mesh;
}

const Writer = struct {
    mesh: StoneMesh,
    style: ChunkMesh.Style,
    stone: Stone = undefined,
    /// Tris written.
    n: usize = 0,

    /// The six quads from ring `lo` up to ring `hi`, facing out.
    fn band(w: *Writer, lo: [6]Vec3, hi: [6]Vec3, color: u32) void {
        for (0..6) |i| {
            const j = (i + 1) % 6;
            w.tri(.{ lo[i], lo[j], hi[j] }, color);
            w.tri(.{ lo[i], hi[j], hi[i] }, color);
        }
    }

    /// One tri, its colour lit by its own normal.
    fn tri(w: *Writer, v: [3]Vec3, color: u32) void {
        const normal = v[1].sub(v[0]).cross(v[2].sub(v[0])).normalize();
        const lit = palette.shade(color, w.style.light(normal) * w.stone.shade);
        for (v, 0..) |p, k| {
            const i = w.n * 3 + k;
            w.mesh.positions[i * 3 ..][0..3].* = .{ p.x, p.y, p.z };
            std.mem.writeInt(u32, w.mesh.colors[i * 4 ..][0..4], lit, .big); // RGBA byte order
            w.mesh.centers[i * 2 ..][0..2].* = .{ w.stone.center.x, w.stone.center.z };
        }
        w.n += 1;
    }
};

const testing = std.testing;

fn testStone(center: Vec3, up: Vec3) Stone {
    // An irregular hexagon, counter-clockwise round `up` (here, +y).
    const r = [6]f32{ 1, 0.8, 0.9, 1, 0.7, 0.85 };
    var outline: [6]Vec3 = undefined;
    for (&outline, r, 0..) |*o, k, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i)) + 0.1 * k;
        o.* = .{ .x = @cos(a) * k * 0.4, .y = 0, .z = -@sin(a) * k * 0.4 };
    }
    return .{ .cell = .zero, .tri = 0, .center = center, .up = up, .outline = outline, .reach = 0.4, .height = 0.25, .inset = 0.6, .shade = 0.9 };
}

test "each level's tri count, and every tri faces out of the stone" {
    const stones = [_]Stone{ testStone(.{ .x = 2, .y = 1, .z = -3 }, Vec3.up), testStone(.zero, Vec3.up) };
    inline for (.{ Lod.near, Lod.far }) |lod| {
        const m = try build(testing.allocator, &stones, lod, .{});
        defer m.deinit(testing.allocator);
        try testing.expectEqual(stones.len * lod.tris() * 3, m.vertexCount());
        for (0..m.vertexCount() / 3) |t| {
            const p = m.positions[t * 9 ..][0..9];
            const a: Vec3 = .{ .x = p[0], .y = p[1], .z = p[2] };
            const b: Vec3 = .{ .x = p[3], .y = p[4], .z = p[5] };
            const c: Vec3 = .{ .x = p[6], .y = p[7], .z = p[8] };
            const s = stones[t / lod.tris()];
            // The stone's middle, halfway up: every face looks away from it.
            const inside = s.center.add(s.up.scale(s.height / 2));
            const mid = a.add(b).add(c).scale(1.0 / 3.0);
            try testing.expect(b.sub(a).cross(c.sub(a)).dot(mid.sub(inside)) > 0);
            // Each vertex carries its stone's centre.
            try testing.expectEqual(s.center.x, m.centers[t * 6]);
            try testing.expectEqual(s.center.z, m.centers[t * 6 + 5]);
        }
        try testing.expectEqual(0xFF, m.colors[3]);
    }
}

test "the top is lit as a level face of stone colour" {
    const stones = [_]Stone{testStone(.zero, Vec3.up)};
    const style: ChunkMesh.Style = .{};
    const m = try build(testing.allocator, &stones, .far, style);
    defer m.deinit(testing.allocator);
    const last = m.vertexCount() - 1;
    const want = palette.shade(palette.stone_top, style.light(Vec3.up) * stones[0].shade);
    try testing.expectEqual(want, std.mem.readInt(u32, m.colors[last * 4 ..][0..4], .big));
}

test "levels by distance, and when a chunk wants its near mesh" {
    try testing.expectEqual(Lod.near, showsNear(0).?);
    try testing.expectEqual(Lod.far, showsNear(near_distance).?);
    try testing.expectEqual(null, showsNear(far_distance));
    const box = Aabb.ofPositions(&.{ 30, 0, 0, 40, 1, 10 });
    try testing.expect(!wantsNear(box, 0, 0, false));
    try testing.expect(wantsNear(box, 11, 5, false)); // 19 m off
    try testing.expect(wantsNear(box, 5, 5, true)); // 25 m: kept
    try testing.expect(!wantsNear(box, 0, 5, true)); // 30 m: let go
}

test "stones read darker than the sand they lie on, tops lighter than sides" {
    try testing.expect(palette.luma(palette.stone_top) < palette.luma(palette.sand));
    try testing.expect(palette.luma(palette.stone_side) < palette.luma(palette.stone_top));
}
