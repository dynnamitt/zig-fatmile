//! Trees' tris for the GPU: their shapes (`TreeShape`), scaled,
//! turned and moved to where each stands, lit like every prop. One level of
//! detail, shown out to the fog.
const std = @import("std");
const ChunkMesh = @import("ChunkMesh.zig");
const PropMesh = @import("PropMesh.zig");
const TreeShape = @import("TreeShape.zig");
const palette = @import("palette.zig");
const Planted = @import("trees.zig").Planted;

/// How far needles and leaves stray from their colour, as a fraction, so a
/// crown isn't one flat patch.
const foliage_spread: f32 = 0.14;

/// Tris one tree of `shape` is drawn with: its foliage from both sides.
pub fn tris(shape: TreeShape) usize {
    return shape.tris.len + shape.n_foliage;
}

/// @returns {PropMesh} free with `deinit`.
pub fn build(gpa: std.mem.Allocator, trees: []const Planted, style: ChunkMesh.Style) error{OutOfMemory}!PropMesh {
    var n: usize = 0;
    for (trees) |p| n += tris(p.shape);
    var w: PropMesh.Writer = try .init(gpa, n, style);
    for (trees) |planted| {
        const t = planted.tree;
        const shape = planted.shape;
        const kind = @backingInt(shape.species);
        w.prop(t.base, t.shade, null);
        for (shape.tris, 0..) |tri, i| {
            var v = shape.corners(tri);
            for (&v) |*p| p.* = t.toWorld(p.*);
            if (!tri.isFoliage()) {
                w.tri(v, palette.tree_bark[kind]);
                continue;
            }
            // Both tris of a kite take one tone.
            const u: f32 = @floatFromInt((i / 2 *% 2654435761) >> 8 & 0xFF);
            const color = palette.scale(palette.tree_foliage[kind], 1 + foliage_spread * (u / 127.5 - 1));
            w.tri(v, color);
            w.tri(.{ v[0], v[2], v[1] }, color);
        }
    }
    return w.finish();
}

const testing = std.testing;
const test_data = @import("test_data.zig");

test "a tree's mesh: every tri of its shape, foliage twice, round its foot" {
    const shape = try TreeShape.parse(testing.allocator, test_data.trees[0]);
    defer shape.deinit(testing.allocator);
    const planted: Planted = .{ .tree = .forTest(20, -8, 1.5), .shape = shape };
    const m = try build(testing.allocator, &.{ planted, planted }, .{});
    defer m.deinit(testing.allocator);
    try testing.expectEqual(2 * 3 * (shape.tris.len + shape.n_foliage), m.vertexCount());
    const b = m.bounds();
    try testing.expectApproxEqAbs(shape.height * 1.5, b.max.y, 1e-3);
    try testing.expect(b.max.x <= 20 + shape.reach * 1.5 + 1e-3 and b.min.x >= 20 - shape.reach * 1.5 - 1e-3);
    try testing.expectEqual(20, m.centers[0]);
    try testing.expectEqual(0xFF, m.colors[3]); // never size-culled
}
