//! Trees' tris for the GPU: their shapes (`TreeShape`), scaled, turned and
//! moved to where each stands, lit like every prop. Needles and leaves are
//! cards that the shader turns to the eye, the same ones at both levels:
//!
//! - `near`: with all of its wood, within `near_distance`.
//! - `far`: with its thick wood alone, from there out to the fog. The thin
//!   branches are behind the foliage; see `docs/tune-log.md` for the figures.
const std = @import("std");
const ChunkMesh = @import("ChunkMesh.zig");
const PropMesh = @import("PropMesh.zig");
const TreeShape = @import("TreeShape.zig");
const palette = @import("palette.zig");
const Planted = @import("trees.zig").Planted;

/// Trees nearer the eye than this (horizontally, in metres) show their thin
/// branches.
pub const near_distance: f32 = 30;
/// How far needles and leaves stray from their colour, as a fraction, so a
/// crown isn't one flat patch.
const foliage_spread: f32 = 0.14;

/// Tris one tree of `shape` is drawn with at level `lod`.
pub fn tris(shape: TreeShape, lod: PropMesh.Lod) usize {
    var n = woodOf(shape, lod).tris.len;
    for (shape.cards) |c| n += PropMesh.Writer.cardTris(c.widest());
    return n;
}

fn woodOf(shape: TreeShape, lod: PropMesh.Lod) TreeShape.Wood {
    return switch (lod) {
        .near => shape.near,
        .far => shape.far,
    };
}

/// @returns {PropMesh} free with `deinit`.
pub fn build(gpa: std.mem.Allocator, trees: []const Planted, lod: PropMesh.Lod, style: ChunkMesh.Style) error{OutOfMemory}!PropMesh {
    var n: usize = 0;
    for (trees) |p| n += tris(p.shape, lod);
    var w: PropMesh.Writer = try .initCards(gpa, n, style);
    for (trees) |planted| {
        const t = planted.tree;
        const kind = @backingInt(planted.shape.species);
        w.prop(t.base, t.shade, null);
        const wood = woodOf(planted.shape, lod);
        for (wood.tris) |tri| {
            var v = wood.corners(tri);
            for (&v) |*p| p.* = t.toWorld(p.*);
            w.tri(v, palette.tree_bark[kind]);
        }
        for (planted.shape.cards) |c| {
            const tone = @as(f32, @floatFromInt(c.shade)) / 127.5 - 1;
            const color = palette.scale(palette.tree_foliage[kind], 1 + foliage_spread * tone);
            w.card(t.toWorld(c.base), t.toWorld(c.tip), c.width * t.radius, c.widest(), color);
        }
    }
    return w.finish();
}

const testing = std.testing;
const test_data = @import("test_data.zig");

test "a tree's mesh: its wood and every card, round its foot, less of it from afar" {
    for ([_]usize{ 0, test_data.trees.len - 1 }) |i| {
        const shape = try TreeShape.parse(testing.allocator, test_data.trees[i]);
        defer shape.deinit(testing.allocator);
        const planted: Planted = .{ .tree = .forTest(20, -8, 1.5), .shape = shape };
        var boxes: [2]@import("Aabb.zig") = undefined;
        for ([_]PropMesh.Lod{ .near, .far }, &boxes) |lod, *b| {
            const m = try build(testing.allocator, &.{ planted, planted }, lod, .{});
            defer m.deinit(testing.allocator);
            try testing.expectEqual(2 * 3 * tris(shape, lod), m.vertexCount());
            b.* = m.bounds();
            try testing.expect(b.max.y >= shape.height * 1.5 - 1e-3);
            try testing.expect(b.max.x <= 20 + shape.reach * 1.5 + 2 and b.min.x >= 20 - shape.reach * 1.5 - 2);
            try testing.expectEqual(20, m.centers[0]);
            try testing.expectEqual(0xFF, m.colors[3]); // never size-culled
        }
        try testing.expect(tris(shape, .far) < tris(shape, .near));
        // Culled by the far one's box alone, near mesh or not.
        try testing.expectEqual(boxes[1], boxes[1].join(boxes[0]));
    }
}
