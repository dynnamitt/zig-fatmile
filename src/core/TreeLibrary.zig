//! The trees the world is planted with: a few shapes per species, grown by
//! flora-core once at startup (`fl_trees`, `gen-ffi/src/flora.rs`, which
//! documents the format) and read in place. A shape is in trunk radii, its
//! trunk's foot at the origin.
//!
//! Each shape also gets its **underside**: over a grid of square bins seen
//! from above, the lowest point of whatever hangs over each. `trees` tests it
//! against the ground to find a shape and turn whose branches touch nothing,
//! and shrooms keep under it.
const std = @import("std");
const Hex = @import("Hex.zig");
const Tree = @import("Tree.zig");
const Vec3 = @import("vec.zig").Vec3;
const TreeLibrary = @This();

/// The species, in the library's order.
pub const Species = enum(u8) { pine, broadleaf };

pub const Tri = extern struct {
    a: u16,
    b: u16,
    c: u16,
    /// flora's `Part`: 0 is wood, the rest kinds of foliage.
    part: u16,

    /// Whether it's half of a flat kite (a needle or leaf), seen from both sides.
    pub fn isFoliage(t: Tri) bool {
        return t.part != 0;
    }
};

/// The lowest point of what hangs over one bin, which is centred on `x`, `z`.
pub const Bin = struct { x: f32, z: f32, y: f32 };
/// A bin's side, in trunk radii.
pub const bin_size: f32 = 0.5;
/// From a bin's centre to its corner.
pub const bin_reach: f32 = bin_size * std.math.sqrt1_2;

/// The trunk may lean out over its hexagon by this fraction and still be
/// over its own hex top (`trees.trunk_margin` leaves at least that much).
pub const trunk_lean: f32 = 0.09;
const apothem = Hex.half_sqrt_3;

/// The longest crown a shape may have, in trunk radii: `trees` works out
/// from it which cells a tree may stand over. flora.rs picks seeds within it.
pub const max_reach: f32 = 6.5;

pub const Shape = struct {
    species: Species,
    vertices: []align(1) const [3]f32,
    /// The trunk's first (`n_trunk` of them), up to its very tip, then the
    /// branches and foliage.
    tris: []align(1) const Tri,
    n_trunk: usize,
    /// How many of `tris` are foliage.
    n_foliage: usize,
    /// The underside of the branches, the foliage and the trunk above
    /// `trunk_height`, lowest bin first.
    crown: []const Bin,
    /// Likewise the trunk's below it, where it leans out past its hexagon by more
    /// than `trunk_lean`.
    lean: []const Bin,
    /// Farthest from the trunk's axis, and highest.
    reach: f32,
    height: f32,
    /// Where the trunk first forks.
    trunk_height: f32,

    /// Tri `t`'s corners.
    pub fn corners(s: Shape, t: Tri) [3]Vec3 {
        var out: [3]Vec3 = undefined;
        for (&out, [_]u16{ t.a, t.b, t.c }) |*o, i| {
            const v = s.vertices[i];
            o.* = .{ .x = v[0], .y = v[1], .z = v[2] };
        }
        return out;
    }
};

shapes: []const Shape,
arena: std.heap.ArenaAllocator,

const magic = "FLTR";
const version: u32 = 2;
const header_len = 12;

/// Reads the library; it keeps views into `bytes`.
/// @param bytes {[]const u8} what `fl_trees` gave; must outlive the library.
/// @returns {TreeLibrary} free with `deinit`.
pub fn parse(gpa: std.mem.Allocator, bytes: []const u8) error{ BadTrees, OutOfMemory }!TreeLibrary {
    if (bytes.len < header_len or !std.mem.eql(u8, bytes[0..4], magic) or int(bytes, 4) != version) return error.BadTrees;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    const n = int(bytes, 8);
    if (n == 0 or n > std.math.maxInt(u8)) return error.BadTrees;
    const shapes = try a.alloc(Shape, n);
    var at: usize = header_len;
    for (shapes) |*s| {
        if (bytes.len - at < 20) return error.BadTrees;
        const species = std.enums.fromInt(Species, int(bytes, at)) orelse return error.BadTrees;
        const n_vertices: usize = int(bytes, at + 4);
        const n_tris: usize = int(bytes, at + 8);
        const n_trunk: usize = int(bytes, at + 12);
        const fork: f32 = @bitCast(int(bytes, at + 16));
        at += 20;
        if (n_vertices > std.math.maxInt(u16) + 1 or n_trunk > n_tris or n_tris > 1 << 20) return error.BadTrees;
        const vertex_bytes = n_vertices * @sizeOf([3]f32);
        const tri_bytes = n_tris * @sizeOf(Tri);
        if (bytes.len - at < vertex_bytes + tri_bytes) return error.BadTrees;
        s.* = .{
            .species = species,
            .vertices = std.mem.bytesAsSlice([3]f32, bytes[at..][0..vertex_bytes]),
            .tris = std.mem.bytesAsSlice(Tri, bytes[at + vertex_bytes ..][0..tri_bytes]),
            .n_trunk = n_trunk,
            .n_foliage = 0,
            .crown = &.{},
            .lean = &.{},
            .reach = 0,
            .height = 0,
            .trunk_height = fork,
        };
        at += vertex_bytes + tri_bytes;
        try measure(s, gpa, a);
    }
    if (at != bytes.len) return error.BadTrees;
    return .{ .shapes = shapes, .arena = arena };
}

pub fn deinit(l: TreeLibrary) void {
    l.arena.deinit();
}

/// The shape of a placed tree.
pub fn of(l: *const TreeLibrary, t: Tree) *const Shape {
    return &l.shapes[t.shape];
}

fn int(bytes: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, bytes[at..][0..4], .little);
}

const Bins = std.AutoArrayHashMapUnmanaged([2]i32, f32);

/// Checks shape `s`'s indices and fills in what is worked out from its tris.
fn measure(s: *Shape, gpa: std.mem.Allocator, arena: std.mem.Allocator) error{ BadTrees, OutOfMemory }!void {
    for (s.vertices) |v| {
        s.reach = @max(s.reach, std.math.hypot(v[0], v[2]));
        s.height = @max(s.height, v[1]);
    }
    if (!(s.reach <= max_reach + 1e-3) or !std.math.isFinite(s.height) or !(s.trunk_height > 0 and s.trunk_height <= s.height)) return error.BadTrees;
    var crown: Bins = .empty;
    defer crown.deinit(gpa);
    var lean: Bins = .empty;
    defer lean.deinit(gpa);
    for (s.tris, 0..) |t, i| {
        if (@max(t.a, t.b, t.c) >= s.vertices.len) return error.BadTrees;
        s.n_foliage += @intFromBool(t.isFoliage());
        const c = s.corners(t);
        const poly: Polygon = .of(c);
        if (i >= s.n_trunk) {
            try addTo(gpa, &crown, poly);
            continue;
        }
        try addTo(gpa, &crown, poly.clip(up, s.trunk_height));
        const below = poly.clip(up.scale(-1), -s.trunk_height);
        // Past any side of its hexagon, widened by `trunk_lean`.
        for (0..6) |k| {
            const angle = std.math.pi / 3.0 * (@as(f32, @floatFromInt(k)) + 0.5);
            try addTo(gpa, &lean, below.clip(.{ .x = @cos(angle), .y = 0, .z = @sin(angle) }, apothem * (1 + trunk_lean)));
        }
    }
    s.crown = try lowestFirst(arena, crown);
    s.lean = try lowestFirst(arena, lean);
}

/// Lowers every bin `poly` hangs over to its lowest point there.
fn addTo(gpa: std.mem.Allocator, bins: *Bins, poly: Polygon) error{OutOfMemory}!void {
    if (poly.n == 0) return;
    var lo: [2]f32 = @splat(std.math.inf(f32));
    var hi: [2]f32 = @splat(-std.math.inf(f32));
    for (poly.p[0..poly.n]) |v| {
        lo = .{ @min(lo[0], v.x), @min(lo[1], v.z) };
        hi = .{ @max(hi[0], v.x), @max(hi[1], v.z) };
    }
    var i = binOf(lo[0]);
    while (i <= binOf(hi[0])) : (i += 1) {
        const x = binStart(i);
        const column = poly.clip(.{ .x = 1, .y = 0, .z = 0 }, x).clip(.{ .x = -1, .y = 0, .z = 0 }, -(x + bin_size));
        var j = binOf(lo[1]);
        while (j <= binOf(hi[1])) : (j += 1) {
            const z = binStart(j);
            const inside = column.clip(.{ .x = 0, .y = 0, .z = 1 }, z).clip(.{ .x = 0, .y = 0, .z = -1 }, -(z + bin_size));
            if (inside.n == 0) continue;
            const gop = try bins.getOrPut(gpa, .{ i, j });
            if (!gop.found_existing) gop.value_ptr.* = std.math.inf(f32);
            for (inside.p[0..inside.n]) |v| gop.value_ptr.* = @min(gop.value_ptr.*, v.y);
        }
    }
}

fn binOf(v: f32) i32 {
    return @intFromFloat(@floor(v / bin_size));
}

fn binStart(i: i32) f32 {
    return @as(f32, @floatFromInt(i)) * bin_size;
}

fn lowestFirst(arena: std.mem.Allocator, bins: Bins) error{OutOfMemory}![]const Bin {
    const out = try arena.alloc(Bin, bins.count());
    for (out, bins.keys(), bins.values()) |*b, k, y| {
        b.* = .{ .x = binStart(k[0]) + bin_size / 2, .z = binStart(k[1]) + bin_size / 2, .y = y };
    }
    std.mem.sort(Bin, out, {}, struct {
        fn lower(_: void, a: Bin, b: Bin) bool {
            return a.y < b.y;
        }
    }.lower);
    return out;
}

const up: Vec3 = .{ .x = 0, .y = 1, .z = 0 };

/// A flat convex polygon: a tri, cut by planes. A flat piece is lowest at one
/// of its corners, so a bin's lowest point is exact.
const Polygon = struct {
    /// A tri cut at the fork's height, by a side of the hexagon and by the 4
    /// of a bin: 1 more corner each.
    p: [3 + 6]Vec3,
    n: usize,

    fn of(c: [3]Vec3) Polygon {
        var out: Polygon = .{ .p = undefined, .n = 3 };
        out.p[0..3].* = c;
        return out;
    }

    /// The part of it where `n·p >= d`.
    fn clip(poly: Polygon, normal: Vec3, d: f32) Polygon {
        var out: Polygon = .{ .p = undefined, .n = 0 };
        for (0..poly.n) |i| {
            const a = poly.p[i];
            const b = poly.p[(i + 1) % poly.n];
            const da = normal.dot(a) - d;
            const db = normal.dot(b) - d;
            if (da >= 0) out.push(a);
            if ((da >= 0) != (db >= 0)) out.push(a.add(b.sub(a).scale(da / (da - db))));
        }
        return out;
    }

    fn push(poly: *Polygon, v: Vec3) void {
        // Rounding can make a sliver cross a plane more than twice.
        if (poly.n == poly.p.len) return;
        poly.p[poly.n] = v;
        poly.n += 1;
    }
};

const testing = std.testing;
const test_data = @import("test_data.zig");

test "the game's library: both species, trunk first, foliage last seen" {
    const l = try parse(testing.allocator, test_data.tree_bytes);
    defer l.deinit();
    var per: [2]usize = @splat(0);
    for (l.shapes) |s| {
        per[@backingInt(s.species)] += 1;
        try testing.expect(s.n_foliage > 100 and s.n_foliage < s.tris.len / 2);
        try testing.expect(s.trunk_height > 2 and s.trunk_height < s.height);
        for (s.tris[0..s.n_trunk]) |t| try testing.expectEqual(0, t.part);
        // Its foot is a hexagon with a corner on +x, as the cells' tops are.
        for (s.vertices[0..6]) |v| try testing.expectEqual(0, v[1]);
        try testing.expectApproxEqAbs(1, @abs(s.vertices[0][0]), 1e-5);
    }
    try testing.expect(per[0] >= 4 and per[1] >= 4);
}

test "undersides: no branch, needle or trunk above the fork is lower than its bin, anywhere along its tris" {
    const l = try parse(testing.allocator, test_data.tree_bytes);
    defer l.deinit();
    for (l.shapes) |s| {
        var bins: Bins = .empty;
        defer bins.deinit(testing.allocator);
        for (s.crown, 0..) |b, i| {
            if (i > 0) try testing.expect(b.y >= s.crown[i - 1].y);
            try bins.put(testing.allocator, .{ binOf(b.x), binOf(b.z) }, b.y);
        }
        for (s.tris, 0..) |t, i| {
            const c = s.corners(t);
            for ([_][2]f32{ .{ 0.3, 0.3 }, .{ 0.05, 0.9 }, .{ 0.5, 0.02 }, .{ 0.1, 0.1 } }) |w| {
                const p = c[0].add(c[1].sub(c[0]).scale(w[0])).add(c[2].sub(c[0]).scale(w[1]));
                if (i < s.n_trunk and p.y < s.trunk_height) continue;
                const y = bins.get(.{ binOf(p.x), binOf(p.z) }) orelse continue; // on a bin's very edge
                try testing.expect(p.y >= y - 1e-4);
            }
        }
    }
}

test "a polygon clips to the side asked for" {
    const tri: Polygon = .of(.{ .zero, .{ .x = 2, .y = 2, .z = 0 }, .{ .x = 0, .y = 0, .z = 2 } });
    const right = tri.clip(.{ .x = 1, .y = 0, .z = 0 }, 1);
    try testing.expectEqual(3, right.n);
    for (right.p[0..right.n]) |p| try testing.expect(p.x >= 1 and p.y >= 1);
    try testing.expectEqual(0, tri.clip(.{ .x = 1, .y = 0, .z = 0 }, 3).n);
}

test "garbled bytes are errors" {
    const b = test_data.tree_bytes;
    try testing.expectError(error.BadTrees, parse(testing.allocator, b[0..8]));
    try testing.expectError(error.BadTrees, parse(testing.allocator, b[0 .. b.len - 1]));
    try testing.expectError(error.BadTrees, parse(testing.allocator, b[4..]));
}
