//! Trees' tris for the GPU: their shapes (`TreeShape`), scaled, turned and
//! moved to where each stands, lit like every prop. Needles and leaves are
//! cards that the shader turns to the eye. Leaves are the same at every
//! level; each needle card is a tuft of slivers (`TreeShape.Card.tuft`):
//!
//! - `far`: with its thick wood alone and `far_needles` a tuft, from
//!   `near_distance` out to the fog. The thin branches are behind the
//!   foliage; see `docs/tune-log.md` for the figures.
//! - `near`: with all of its wood and the same needles, within `near_distance`.
//! - `near_full`: instead of `near`, when the player asks for full needles (off
//!   by default). A tuft starts as the far one; coming closer, more of its
//!   `near_needles` grow in while all get narrower (`needleWidth`), so it
//!   covers as much.
const std = @import("std");
const ChunkMesh = @import("ChunkMesh.zig");
const PropMesh = @import("PropMesh.zig");
const TreeShape = @import("TreeShape.zig");
const Aabb = @import("Aabb.zig");
const palette = @import("palette.zig");
const Planted = @import("trees.zig").Planted;

/// How much of a tree is drawn.
pub const Lod = enum { near, near_full, far };

/// Trees nearer the eye than this (horizontally, in metres) show their thin
/// branches.
pub const near_distance: f32 = 30;
/// Needles a tuft, and at the most up close with full needles.
pub const far_needles = 3;
pub const near_needles = 9;
/// The narrowest a needle gets up close, over its width from afar: with all of
/// its tuft shown, that covers as much.
pub const least_width = @as(f32, far_needles) / near_needles;
/// How wide a needle is from afar, over its tuft's width.
const needle_width: f32 = 0.22;
/// How far needles and leaves stray from their colour, as a fraction, so a
/// crown isn't one flat patch.
const foliage_spread: f32 = 0.14;

/// Tris one tree of `shape` is drawn with at level `lod`.
pub fn tris(shape: TreeShape, lod: Lod) usize {
    var n = woodOf(shape, lod).tris.len;
    for (shape.cards) |c| n += if (c.part == .needle) needles(lod) else PropMesh.Writer.card_tris;
    return n;
}

fn needles(lod: Lod) usize {
    return switch (lod) {
        .near_full => near_needles,
        .near, .far => far_needles,
    };
}

/// How wide needle `rank` at `near_full` is `distance` from the eye, over its
/// width from afar: narrower the nearer, so it's as wide on screen all the way,
/// while more of its tuft grow in, one by one, to cover as much. The prop shader
/// (`render/props.zig`) does the same: change both together.
pub fn needleWidth(distance: f32, rank: usize) f32 {
    const share = std.math.clamp(distance / near_distance, least_width, 1);
    return share * std.math.clamp(far_needles / share - @as(f32, @floatFromInt(rank)), 0, 1);
}

/// The box round `trees` at every level, for culling.
/// @param far {PropMesh} their far mesh: the needles of `near_full` reach past it
///   by no more than a tuft's width.
pub fn bounds(trees: []const Planted, far: PropMesh) Aabb {
    var widest: f32 = 0;
    for (trees) |p| for (p.shape.cards) |c| {
        if (c.part == .needle) widest = @max(widest, c.width * p.tree.radius);
    };
    return far.bounds().grown(widest);
}

fn woodOf(shape: TreeShape, lod: Lod) TreeShape.Wood {
    return switch (lod) {
        .near, .near_full => shape.near,
        .far => shape.far,
    };
}

/// @returns {PropMesh} free with `deinit`.
pub fn build(gpa: std.mem.Allocator, trees: []const Planted, lod: Lod, style: ChunkMesh.Style) error{OutOfMemory}!PropMesh {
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
            const base = t.toWorld(c.base);
            if (c.part == .needle) {
                const tuft = c.tuft();
                for (0..needles(lod)) |rank| {
                    const needle = tuft.needle(rank);
                    w.needle(base, t.toWorld(needle.tip), needle_width * c.width * t.radius, if (lod == .near_full) rank else null, foliage(kind, needle.tone));
                }
            } else w.card(base, t.toWorld(c.tip), c.width * t.radius, c.widest(), foliage(kind, @as(f32, @floatFromInt(c.shade)) / 255));
        }
    }
    return w.finish();
}

/// The colour of a needle or leaf of species `kind`, `tone` (`0..1`) from dark
/// to light.
fn foliage(kind: usize, tone: f32) u32 {
    return palette.scale(palette.tree_foliage[kind], 1 + foliage_spread * (2 * tone - 1));
}

const testing = std.testing;
const test_data = @import("test_data.zig");

test "a tree's mesh: its wood and every card, round its foot, less of it from afar" {
    for ([_]usize{ 0, test_data.trees.len - 1 }) |i| {
        const shape = try TreeShape.parse(testing.allocator, test_data.trees[i]);
        defer shape.deinit(testing.allocator);
        const planted: Planted = .{ .tree = .forTest(20, -8, 1.5), .shape = shape };
        var boxes: [3]Aabb = undefined;
        var whole: Aabb = undefined;
        for ([_]Lod{ .near, .near_full, .far }, &boxes) |lod, *b| {
            const m = try build(testing.allocator, &.{ planted, planted }, lod, .{});
            defer m.deinit(testing.allocator);
            try testing.expectEqual(2 * 3 * tris(shape, lod), m.vertexCount());
            b.* = m.bounds();
            if (lod == .far) whole = bounds(&.{planted}, m);
            try testing.expect(b.max.y >= shape.height * 1.5 - 1e-3);
            try testing.expect(b.max.x <= 20 + shape.reach * 1.5 + 2 and b.min.x >= 20 - shape.reach * 1.5 - 2);
            try testing.expectEqual(20, m.centers[0]);
            try testing.expectEqual(0xFF, m.colors[3]); // never size-culled
        }
        try testing.expect(tris(shape, .far) < tris(shape, .near));
        // Full needles: more a tuft, for the pine only.
        try testing.expectEqual(shape.species == .pine, tris(shape, .near) < tris(shape, .near_full));
        // Culled by one box, near mesh or not.
        for (boxes) |b| try testing.expectEqual(whole, whole.join(b));
    }
}

test "a tuft's needles cover as much at any distance, and are the far ones where the levels meet" {
    for ([_]f32{ 1, 8, 10, 13.7, 22, near_distance, 60 }) |d| {
        var sum: f32 = 0;
        for (0..near_needles) |rank| {
            const width = needleWidth(d, rank);
            if (d >= near_distance) try testing.expectEqual(@as(f32, if (rank < far_needles) 1 else 0), width);
            sum += width;
        }
        try testing.expectApproxEqAbs(far_needles, sum, 1e-4);
    }
}
