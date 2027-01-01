//! Props' renderable triangles (stones, `stone_mesh`; shrooms,
//! `shroom_mesh`) as flat vertex arrays ready for a GPU upload, lit like the
//! terrain (`ChunkMesh.Style`). Each vertex also carries its prop's centre,
//! so a shader can show each prop whole at exactly one level by its own
//! distance: `near` within `near_distance`, `far` from there out to
//! `far_distance`, dissolving over the last `dissolve_distance`. A small prop also stops showing at `cull_per_metre` × its
//! size, carried in its vertices' alpha byte (`Writer.prop`). `Writer`
//! fills one.
const std = @import("std");
const ChunkMesh = @import("ChunkMesh.zig");
const geom = @import("geom");
const Vec3 = geom.Vec3;
const Aabb = @import("Aabb.zig");
const palette = @import("palette.zig");
const sky = @import("sky.zig");
const PropMesh = @This();

/// Level of detail: how many rings a prop is drawn with.
pub const Lod = geom.Lod;

/// Props nearer the eye than this (horizontally, in metres) are drawn at
/// `near`; the rest at `far`, out to `far_distance`.
pub const near_distance: f32 = 20;
/// Past this no prop is drawn: the fog has wholly covered it.
pub const far_distance: f32 = sky.fog_end;
/// Over the last metres before that a prop dissolves, dot by dot: a tall tree
/// stands over the horizon, where the sky is darker than the fog, so cut off
/// at once it would pop.
pub const dissolve_distance: f32 = 15;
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
/// 4 floats per vertex (a GPU tangent), or none if it has no cards
/// (`Writer.card`): the way along its card, as long as the vertex lies to the
/// side of it, so a shader can turn the card to the eye. Zero for the rest.
/// The last is `rank` + 1 of a needle that thins out up close
/// (`tree_mesh.needleWidth`), else 0.
asides: []f32,

pub fn vertexCount(m: PropMesh) usize {
    return m.positions.len / 3;
}

/// The box round every vertex, for culling.
pub fn bounds(m: PropMesh) Aabb {
    var widest: f32 = 0;
    var i: usize = 0;
    while (i < m.asides.len) : (i += 4) widest = @max(widest, (Vec3{ .x = m.asides[i], .y = m.asides[i + 1], .z = m.asides[i + 2] }).length());
    return Aabb.ofPositions(m.positions).grown(widest);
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
    gpa.free(m.asides);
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

    /// A writer for exactly `tris` tris, none of them cards'; `finish` checks
    /// they all came.
    pub fn init(gpa: std.mem.Allocator, tris: usize, style: ChunkMesh.Style) error{OutOfMemory}!Writer {
        return sized(gpa, tris, 0, style);
    }

    /// Likewise, some of them cards'.
    pub fn initCards(gpa: std.mem.Allocator, tris: usize, style: ChunkMesh.Style) error{OutOfMemory}!Writer {
        return sized(gpa, tris, 4 * 3 * tris, style);
    }

    fn sized(gpa: std.mem.Allocator, tris: usize, n_asides: usize, style: ChunkMesh.Style) error{OutOfMemory}!Writer {
        const n = tris * 3;
        const positions = try gpa.alloc(f32, n * 3);
        errdefer gpa.free(positions);
        const colors = try gpa.alloc(u8, n * 4);
        errdefer gpa.free(colors);
        const centers = try gpa.alloc(f32, n * 2);
        errdefer gpa.free(centers);
        const asides = try gpa.alloc(f32, n_asides);
        @memset(asides, 0);
        return .{ .mesh = .{ .positions = positions, .colors = colors, .centers = centers, .asides = asides }, .style = style };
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
        w.lit(v, colors, w.style.light(v[1].sub(v[0]).cross(v[2].sub(v[0])).normalize()));
    }

    /// Tris `card` takes.
    pub const card_tris = 2;

    /// A needle: a sliver pointed at both ends, one tri, one side of it the
    /// line from `base` to `tip` and its third corner `width` off that, turned
    /// to the eye by the shader. Only in a mesh of `initCards`.
    /// @param rank {?usize} its place in its tuft, if it thins out up close
    ///   (`tree_mesh.needleWidth`); null keeps it at `width`, for a mesh without
    ///   the needles that would grow in to make up for it.
    pub fn needle(w: *Writer, base: Vec3, tip: Vec3, width: f32, rank: ?usize, color: u32) void {
        const along = tip.sub(base).normalize();
        w.aside(.{ .zero, along.scale(width), .zero }, if (rank) |r| @floatFromInt(r + 1) else 0);
        w.lit(.{ base, base.lerp(tip, needle_widest), tip }, @splat(color), w.cardLight(along));
    }

    /// How far along a needle it is widest.
    const needle_widest = 0.4;

    /// The light on a card or needle along `along`, lit as if it faced the
    /// sky; in the toon look always `toon_side`, so cards turned to the eye
    /// keep one tone.
    fn cardLight(w: *const Writer, along: Vec3) f32 {
        return if (w.style.toon) ChunkMesh.toon_side else w.style.light(skyward(along));
    }

    /// The normal of a card along `along` that faces the sky as far as it can.
    fn skyward(along: Vec3) Vec3 {
        const normal = Vec3.up.sub(along.scale(along.y));
        return if (normal.length() > 1e-3) normal.normalize() else .{ .x = 1, .y = 0, .z = 0 };
    }

    /// A flat kite round the line from `base` to `tip`, turned to the eye by
    /// the shader, `width` wide where it's `widest` (`0..1` along the line).
    /// Lit as if it faced the sky, as far as its line lets it. Only in a mesh of `initCards`.
    pub fn card(w: *Writer, base: Vec3, tip: Vec3, width: f32, widest: f32, color: u32) void {
        const along = tip.sub(base).normalize();
        const light = w.cardLight(along);
        const middle = base.lerp(tip, widest);
        const right = along.scale(width / 2);
        const left = right.scale(-1);
        // Counter-clockwise as the eye sees them.
        w.aside(.{ left, right, .zero }, 0);
        w.lit(.{ middle, middle, tip }, @splat(color), light);
        w.aside(.{ left, .zero, right }, 0);
        w.lit(.{ middle, base, middle }, @splat(color), light);
    }

    /// Sets how far aside the next tri's corners lie, and its `last` (`asides`).
    fn aside(w: *Writer, by: [3]Vec3, last: f32) void {
        for (by, 0..) |a, k| w.mesh.asides[(w.n * 3 + k) * 4 ..][0..4].* = .{ a.x, a.y, a.z, last };
    }

    /// One tri, each vertex's colour lit by `by` (`ChunkMesh.Style.light`).
    fn lit(w: *Writer, v: [3]Vec3, colors: [3]u32, by: f32) void {
        const light = by * w.shade;
        const first = geom.color.shade(colors[0], light); // most tris have one colour
        for (v, colors, 0..) |p, color, k| {
            const i = w.n * 3 + k;
            w.mesh.positions[i * 3 ..][0..3].* = .{ p.x, p.y, p.z };
            std.mem.writeInt(u32, w.mesh.colors[i * 4 ..][0..4], if (color == colors[0]) first else geom.color.shade(color, light), .big); // RGBA byte order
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
    const ring = geom.outline.regular(1, 0);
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
    try testing.expectEqual(geom.color.shade(palette.sand, style.light(Vec3.up) * 0.5), std.mem.readInt(u32, m.colors[0..4], .big));
}

test "a card: its line, its corners aside, and room for them in the bounds" {
    const n = 1 + Writer.card_tris;
    var w: Writer = try .initCards(testing.allocator, n + 1, .{});
    w.prop(.zero, 1, null);
    w.needle(.zero, .{ .x = 0, .y = 2, .z = 0 }, 0.5, 4, palette.sand);
    w.card(.zero, .{ .x = 0, .y = 2, .z = 0 }, 1, 0.4, palette.sand);
    w.tri(.{ .zero, .up, .{ .x = 0, .y = 0, .z = 1 } }, palette.sand);
    const m = w.finish();
    defer m.deinit(testing.allocator);
    // As the shader turns them: every tri faces an eye anywhere round it.
    for ([_]Vec3{ .{ .x = 9, .y = 1, .z = 0 }, .{ .x = -3, .y = 5, .z = 7 } }) |eye| {
        var area: f32 = 0;
        for (0..n) |t| {
            var v = m.triangle(t);
            for (&v, 0..) |*p, k| {
                const a = m.asides[(t * 3 + k) * 4 ..][0..3];
                const along: Vec3 = .{ .x = a[0], .y = a[1], .z = a[2] };
                if (along.length() > 0) p.* = p.add(along.cross(eye.sub(p.*)).normalize().scale(along.length()));
            }
            const normal = v[1].sub(v[0]).cross(v[2].sub(v[0]));
            try testing.expect(normal.dot(eye.sub(v[0])) > 0);
            area += normal.length() / 2;
        }
        try testing.expectApproxEqAbs(0.5 * 2 / 2.0 + 1 * 2 / 2.0, area, 1e-3);
    }
    for (0..n * 3) |v| try testing.expectEqual(if (v < 3) @as(f32, 5) else 0, m.asides[v * 4 + 3]);
    for (m.asides[n * 12 ..]) |a| try testing.expectEqual(0, a);
    const b = m.bounds();
    try testing.expectApproxEqAbs(-0.5, b.min.x, 1e-6);
    try testing.expectApproxEqAbs(2.5, b.max.y, 1e-6);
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

test "under toon, leaf cards and needles take the side tone" {
    const style: ChunkMesh.Style = .{ .toon = true };
    var w = try Writer.initCards(testing.allocator, Writer.card_tris + 1, style);
    w.card(.zero, Vec3.up, 0.2, 0.5, palette.sand);
    w.needle(.zero, .{ .x = 1, .y = 0, .z = 0 }, 0.05, null, palette.sand);
    const m = w.finish();
    defer m.deinit(testing.allocator);
    const want = geom.color.shade(palette.sand, ChunkMesh.toon_side);
    for (0..m.vertexCount()) |i| try testing.expectEqual(want, std.mem.readInt(u32, m.colors[i * 4 ..][0..4], .big));
}
