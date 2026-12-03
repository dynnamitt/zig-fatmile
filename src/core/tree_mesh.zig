//! Trees' meshes (`PropMesh`). Each kind's shape is built once in tree space
//! (`Shapes`, from `gran`) at both levels, and each tree is a copy of its
//! kind's, scaled, slimmed and turned (`Tree.place`).
//!
//! - `near`: every level the union of its 6 fronds (`gran.level`), and the
//!   stem: 726 (young gran) to 1878 (perfect christmas) tris.
//! - `far`: each level a closed 12-pointed star (its 6 frond tips and the
//!   corners between them, under an apex over the stem and over one under
//!   it), 24 tris a level, and the stem: 102 to 294.
//!
//! Needles pale from `palette.needles` by the stem to `palette.needles_tip`
//! at the tips, scaled by the tree's `tone`; the stem is `palette.bark`.
//! Trees are never culled by size: they show to the fog.
const std = @import("std");
const Tree = @import("Tree.zig");
const ChunkMesh = @import("ChunkMesh.zig");
const PropMesh = @import("PropMesh.zig");
const Aabb = @import("Aabb.zig");
const Vec3 = @import("vec.zig").Vec3;
const gran = @import("gran.zig");
const palette = @import("palette.zig");

/// One kind's tris at one level in tree space, 3 corners each, and a colour
/// per corner. A corner at `y` 0 is on the stem's foot: it sinks with the tree.
pub const Shape = struct {
    corners: []Vec3,
    colors: []u32,
    /// The stem's tris come last, from this one on: bark, not toned.
    stem_from: usize,

    pub fn tris(s: Shape) usize {
        return s.corners.len / 3;
    }

    fn deinit(s: Shape, gpa: std.mem.Allocator) void {
        gpa.free(s.corners);
        gpa.free(s.colors);
    }
};

/// Every kind's shape at both levels. Build once with `init`.
pub const Shapes = struct {
    by_lod: std.EnumArray(PropMesh.Lod, std.EnumArray(Tree.Kind, Shape)),

    pub fn init(gpa: std.mem.Allocator) error{OutOfMemory}!Shapes {
        var s: Shapes = .{ .by_lod = .initUndefined() };
        var done: usize = 0;
        errdefer s.free(gpa, done);
        for (std.enums.values(PropMesh.Lod)) |lod| for (std.enums.values(Tree.Kind)) |k| {
            const shape = switch (lod) {
                .near => try nearShape(gpa, k.params()),
                .far => try farShape(gpa, k.params()),
            };
            s.by_lod.getPtr(lod).set(k, shape);
            done += 1;
        };
        return s;
    }

    pub fn deinit(s: *const Shapes, gpa: std.mem.Allocator) void {
        s.free(gpa, std.math.maxInt(usize));
    }

    pub fn get(s: *const Shapes, kind: Tree.Kind, lod: PropMesh.Lod) Shape {
        return s.by_lod.get(lod).get(kind);
    }

    /// Frees the first `n` shapes, in `init`'s order.
    fn free(s: *const Shapes, gpa: std.mem.Allocator, n: usize) void {
        var i: usize = 0;
        for (s.by_lod.values) |kinds| for (kinds.values) |shape| {
            if (i == n) return;
            shape.deinit(gpa);
            i += 1;
        };
    }
};

/// A shape being built.
const Builder = struct {
    corners: std.ArrayList(Vec3) = .empty,
    colors: std.ArrayList(u32) = .empty,
    stem_from: usize = 0,

    fn tri(b: *Builder, gpa: std.mem.Allocator, v: [3]gran.V, colors: [3]u32) error{OutOfMemory}!void {
        for (v, colors) |p, c| {
            try b.corners.append(gpa, .{ .x = p[0], .y = p[1], .z = p[2] });
            try b.colors.append(gpa, c);
        }
    }

    /// The tris of `m`, coloured by `colorOf(corner)`.
    fn mesh(b: *Builder, gpa: std.mem.Allocator, m: gran.Mesh, ctx: anytype) error{OutOfMemory}!void {
        for (m.tris.items) |t| {
            const v: [3]gran.V = .{ m.v.items[t[0]], m.v.items[t[1]], m.v.items[t[2]] };
            try b.tri(gpa, v, .{ ctx.colorOf(v[0]), ctx.colorOf(v[1]), ctx.colorOf(v[2]) });
        }
    }

    /// Appends the stem, last, and hands over the shape.
    fn stemAndFinish(b: *Builder, gpa: std.mem.Allocator, l: gran.Layout) error{OutOfMemory}!Shape {
        b.stem_from = b.corners.items.len / 3;
        var m: gran.Mesh = .{};
        defer m.deinit(gpa);
        try gran.stem(gpa, l, &m);
        try b.mesh(gpa, m, Bark{});
        return b.finish(gpa);
    }

    fn finish(b: *Builder, gpa: std.mem.Allocator) error{OutOfMemory}!Shape {
        const corners = try b.corners.toOwnedSlice(gpa);
        errdefer gpa.free(corners);
        return .{ .corners = corners, .colors = try b.colors.toOwnedSlice(gpa), .stem_from = b.stem_from };
    }

    fn deinit(b: *Builder, gpa: std.mem.Allocator) void {
        b.corners.deinit(gpa);
        b.colors.deinit(gpa);
    }
};

/// Needles at fraction `f` of a frond's length out from the stem.
fn needleColor(f: f32) u32 {
    return palette.lerp(palette.needles, palette.needles_tip, std.math.clamp(f, 0, 1));
}

/// Colours a level's corners by how far out they are.
const ByReach = struct {
    len: f32,
    fn colorOf(c: ByReach, p: gran.V) u32 {
        return needleColor(std.math.hypot(p[0], p[2]) / c.len);
    }
};

const Bark = struct {
    fn colorOf(_: Bark, _: gran.V) u32 {
        return palette.bark;
    }
};

fn nearShape(gpa: std.mem.Allocator, p: gran.Params) error{OutOfMemory}!Shape {
    const l = gran.layout(p);
    var b: Builder = .{};
    defer b.deinit(gpa);
    for (0..l.n) |i| {
        var m: gran.Mesh = .{};
        defer m.deinit(gpa);
        try gran.level(gpa, l, p, i, &m);
        try b.mesh(gpa, m, ByReach{ .len = l.len[i] });
    }
    return b.stemAndFinish(gpa, l);
}

/// Each level a closed star: a rim of 12 corners, the 6 frond tips (at
/// their droop) and between each two fronds the corner of their sides at the
/// bend, joined to an apex over the stem at the fronds' thickness and one as
/// far under it. The fronds' silhouette, as one solid.
fn farShape(gpa: std.mem.Allocator, p: gran.Params) error{OutOfMemory}!Shape {
    const l = gran.layout(p);
    var b: Builder = .{};
    defer b.deinit(gpa);
    for (0..l.n) |i| {
        const len = l.len[i];
        const half = p.w * len * 0.5;
        const bend = 0.35 * len;
        const up: gran.V = .{ 0, half * p.t, 0 };
        const down: gran.V = .{ 0, -half * p.t, 0 };
        // Counter-clockwise from above, as `gran.place` turns: tip, valley, tip, …
        var rim: [12]gran.V = undefined;
        var reach: [12]f32 = undefined;
        for (0..6) |j| {
            const yaw = std.math.degreesToRadians(@as(f32, @floatFromInt(j)) * 60);
            rim[2 * j] = gran.place(.{ len, -l.droop[i] * len, 0 }, yaw, 0);
            reach[2 * j] = 1;
            // Halfway round to the next frond, at its side corner's reach.
            const valley = std.math.hypot(bend, half);
            rim[2 * j + 1] = gran.place(.{ valley, 0, 0 }, yaw + std.math.degreesToRadians(30.0), 0);
            reach[2 * j + 1] = valley / len;
        }
        const turn = std.math.degreesToRadians(@as(f32, @floatFromInt(i)) * gran.zigzag_deg);
        for (0..12) |k| {
            const a = rim[k];
            const c = rim[(k + 1) % 12];
            const ca = needleColor(reach[k]);
            const cc = needleColor(reach[(k + 1) % 12]);
            const ci = needleColor(0);
            // Counter-clockwise seen from outside: from above, and from below.
            const faces = [2]struct { [3]gran.V, [3]u32 }{
                .{ .{ up, a, c }, .{ ci, ca, cc } },
                .{ .{ down, c, a }, .{ ci, cc, ca } },
            };
            for (faces) |f| {
                var placed: [3]gran.V = undefined;
                for (f[0], &placed) |v, *o| o.* = gran.place(v, turn, l.y[i]);
                try b.tri(gpa, placed, f[1]);
            }
        }
    }
    return b.stemAndFinish(gpa, l);
}

/// How far a stem's foot sinks below `Tree.sink`, as a fraction of its
/// radius, so no sliver of a gap shows.
const bury = 0.1;

/// The box round every tree in `trees`, either level, for culling: built
/// before a mesh is, so a chunk knows whether it wants one. Empty if none.
pub fn bounds(trees: []const Tree) Aabb {
    var b: Aabb = .empty;
    for (trees) |t| {
        // The tips droop below their level, never below the foot.
        b = b.include(.{ .x = t.center.x - t.reach, .y = baseY(t), .z = t.center.z - t.reach });
        b = b.include(.{ .x = t.center.x + t.reach, .y = t.topY(), .z = t.center.z + t.reach });
    }
    return b;
}

fn baseY(t: Tree) f32 {
    return t.center.y - t.sink - bury * t.stemRadius();
}

/// The mesh of `trees` at level `lod`.
/// @param style {ChunkMesh.Style} the sun and ambient light.
/// @returns {PropMesh} free with `deinit`.
pub fn build(gpa: std.mem.Allocator, shapes: *const Shapes, trees: []const Tree, lod: PropMesh.Lod, style: ChunkMesh.Style) error{OutOfMemory}!PropMesh {
    var n: usize = 0;
    for (trees) |t| n += shapes.get(t.kind, lod).tris();
    var w: PropMesh.Writer = try .init(gpa, n, style);
    for (trees) |t| {
        const shape = shapes.get(t.kind, lod);
        w.prop(t.center, t.shade, null);
        const foot = baseY(t);
        const placer = t.placer();
        for (0..shape.tris()) |i| {
            var v: [3]Vec3 = undefined;
            var c: [3]u32 = undefined;
            for (&v, &c, 0..) |*p, *col, k| {
                const corner = shape.corners[i * 3 + k];
                p.* = placer.place(corner);
                if (corner.y == 0) p.y = foot;
                const color = shape.colors[i * 3 + k];
                col.* = if (i >= shape.stem_from) color else palette.scale(color, t.tone);
            }
            w.blend(v, c);
        }
    }
    return w.finish();
}

const testing = std.testing;

test "shapes: near as the gran's union levels and stem, far at 24 tris a level" {
    const shapes: Shapes = try .init(testing.allocator);
    defer shapes.deinit(testing.allocator);
    for (std.enums.values(Tree.Kind)) |k| {
        const l = gran.layout(k.params());
        try testing.expectEqual(l.n * 24 + 6, shapes.get(k, .far).tris());
        const near = shapes.get(k, .near).tris();
        try testing.expect(near > shapes.get(k, .far).tris() and near < l.n * 6 * 34 + 6);
    }
    // As the gran CLI counts them.
    try testing.expectEqual(1878, shapes.get(.perfect_xmas, .near).tris());
    try testing.expectEqual(726, shapes.get(.young_gran, .near).tris());
}

test "far levels: closed and wound outward, so their volume adds up positive" {
    const shapes: Shapes = try .init(testing.allocator);
    defer shapes.deinit(testing.allocator);
    const far = shapes.get(.perfect_xmas, .far);
    // The stem's open foot lies on the origin's plane, so it adds nothing.
    var vol: f32 = 0;
    for (0..far.tris()) |i| {
        const a = far.corners[i * 3];
        const b = far.corners[i * 3 + 1];
        const c = far.corners[i * 3 + 2];
        vol += a.dot(b.cross(c)) / 6;
    }
    try testing.expect(vol > 0);
}

test "build: one copy per tree, its foot sunk, within its bounds" {
    const shapes: Shapes = try .init(testing.allocator);
    defer shapes.deinit(testing.allocator);
    var a: Tree = .forTest(.perfect_xmas, 0, 0, 6);
    a.sink = 0.05;
    const b: Tree = .forTest(.slim_gran, 10, 4, 8);
    const trees = [_]Tree{ a, b };
    for ([_]PropMesh.Lod{ .near, .far }) |lod| {
        const m = try build(testing.allocator, &shapes, &trees, lod, .{});
        defer m.deinit(testing.allocator);
        try testing.expectEqual(shapes.get(.perfect_xmas, lod).tris() + shapes.get(.slim_gran, lod).tris(), m.vertexCount() / 3);
        const box = bounds(&trees);
        const got = m.bounds();
        try testing.expect(got.min.x >= box.min.x - 1e-3 and got.max.x <= box.max.x + 1e-3);
        try testing.expect(got.min.z >= box.min.z - 1e-3 and got.max.z <= box.max.z + 1e-3);
        try testing.expect(got.max.y <= box.max.y + 1e-3);
        try testing.expectApproxEqAbs(-0.05 - bury * a.stemRadius(), got.min.y, 1e-5);
        // Never size-culled.
        try testing.expectEqual(0xFF, m.colors[3]);
    }
}
