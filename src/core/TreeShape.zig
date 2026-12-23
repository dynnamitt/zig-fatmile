//! One grown tree's shape: the bytes `fl_tree` gives (`gen-ffi/src/flora.rs`,
//! which documents the format), read in place, in trunk radii with the
//! trunk's foot at the origin.
//!
//! It also gets its **underside**: over a grid of square bins seen from
//! above, the lowest point of whatever hangs over each. `trees` tests it
//! against the ground to find a tree and turn whose branches touch nothing,
//! and shrooms keep under it.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const Hex = @import("Hex.zig");
const Vec3 = @import("vec.zig").Vec3;
const TreeShape = @This();

/// The species, in the order of flora.rs's `KINDS`.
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

/// The lowest point (`y`) of what hangs over one bin, which is centred on `x`, `z`.
pub const Bin = Vec3;
/// A bin's side, in trunk radii.
pub const bin_size: f32 = 1;
/// From a bin's centre to its corner.
pub const bin_reach: f32 = bin_size * std.math.sqrt1_2;

/// The trunk may lean out over its hexagon by this fraction and still be
/// over its own hex top (`trees.trunk_margin` leaves at least that much).
pub const trunk_lean: f32 = 0.09;
const apothem = Hex.half_sqrt_3;

species: Species,
vertices: []align(1) const Vec3,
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
/// The lowest corner of anything but the trunk.
lowest: Vec3,
/// How high the bare trunk goes up over its foot.
trunk_height: f32,
/// What it was read from: `vertices` and `tris` are views into it.
bytes: []const u8,

/// Tri `t`'s corners.
pub fn corners(s: TreeShape, t: Tri) [3]Vec3 {
    return .{ s.vertices[t.a], s.vertices[t.b], s.vertices[t.c] };
}

const magic = "FLTR";
const version: u32 = 3;
const header_len = 28;
/// Farther than any tree reaches: past it the bytes are garbled.
const reach_limit: f32 = 100;

/// Reads a tree and works out its underside.
/// @param bytes {[]const u8} what `fl_tree` gave; it is copied.
/// @returns {TreeShape} free with `deinit`.
pub fn parse(gpa: std.mem.Allocator, bytes: []const u8) error{ BadTree, OutOfMemory }!TreeShape {
    return (try read(bytes)).keep(gpa);
}

/// Reads a tree in place: all but its underside, which `keep` works out. That
/// is enough to turn most misfits away, and costs far less.
/// @param bytes {[]const u8} what `fl_tree` gave; must outlive the result,
///   which needs no `deinit`.
pub fn read(bytes: []const u8) error{BadTree}!TreeShape {
    if (bytes.len < header_len or !std.mem.eql(u8, bytes[0..4], magic) or Chunk.readInt(u32, bytes, 4) != version) return error.BadTree;
    const n_vertices: usize = Chunk.readInt(u32, bytes, 12);
    const n_tris: usize = Chunk.readInt(u32, bytes, 16);
    const n_trunk: usize = Chunk.readInt(u32, bytes, 20);
    if (n_vertices > std.math.maxInt(u16) + 1 or n_trunk > n_tris or n_tris > 1 << 20) return error.BadTree;
    if (bytes.len != header_len + n_vertices * @sizeOf(Vec3) + n_tris * @sizeOf(Tri)) return error.BadTree;
    var s: TreeShape = .{
        .species = std.enums.fromInt(Species, Chunk.readInt(u32, bytes, 8)) orelse return error.BadTree,
        .vertices = undefined,
        .tris = undefined,
        .n_trunk = n_trunk,
        .n_foliage = 0,
        .crown = &.{},
        .lean = &.{},
        .reach = 0,
        .height = 0,
        .lowest = .{ .x = 0, .y = std.math.inf(f32), .z = 0 },
        .trunk_height = @bitCast(Chunk.readInt(u32, bytes, 24)),
        .bytes = undefined,
    };
    s.view(bytes, n_vertices);
    for (s.vertices) |v| {
        s.reach = @max(s.reach, v.planDistance(.zero));
        s.height = @max(s.height, v.y);
    }
    if (!(s.reach <= reach_limit) or !std.math.isFinite(s.height) or !(s.trunk_height > 0 and s.trunk_height <= s.height)) return error.BadTree;
    // The trunk's corners come first, as its tris do.
    var trunk_corners: usize = 0;
    for (s.tris, 0..) |t, i| {
        const last = @max(t.a, t.b, t.c);
        if (last >= s.vertices.len) return error.BadTree;
        if (i < n_trunk) trunk_corners = @max(trunk_corners, @as(usize, last) + 1);
        s.n_foliage += @intFromBool(t.isFoliage());
    }
    for (s.vertices[trunk_corners..]) |v| if (v.y < s.lowest.y) {
        s.lowest = v;
    };
    return s;
}

/// A copy that owns its bytes, with its underside.
/// @returns {TreeShape} free with `deinit`.
pub fn keep(s: TreeShape, gpa: std.mem.Allocator) error{OutOfMemory}!TreeShape {
    var out = s;
    const bytes = try gpa.dupe(u8, s.bytes);
    errdefer gpa.free(bytes);
    out.view(bytes, s.vertices.len);
    const crown: Grid = try .init(gpa, s.reach);
    defer crown.deinit(gpa);
    const lean: Grid = try .init(gpa, s.reach);
    defer lean.deinit(gpa);
    out.drape(crown, lean);
    out.crown = try crown.lowestFirst(gpa);
    errdefer gpa.free(out.crown);
    out.lean = try lean.lowestFirst(gpa);
    return out;
}

pub fn deinit(s: TreeShape, gpa: std.mem.Allocator) void {
    gpa.free(s.crown);
    gpa.free(s.lean);
    gpa.free(s.bytes);
}

/// Points `vertices` and `tris` into `bytes`.
fn view(s: *TreeShape, bytes: []const u8, n_vertices: usize) void {
    const tris_at = header_len + n_vertices * @sizeOf(Vec3);
    s.vertices = std.mem.bytesAsSlice(Vec3, bytes[header_len..tris_at]);
    s.tris = std.mem.bytesAsSlice(Tri, bytes[tris_at..]);
    s.bytes = bytes;
}

/// Lowers `crown` and `lean` to what the fields of those names hold.
fn drape(s: TreeShape, crown: Grid, lean: Grid) void {
    for (s.tris[s.n_trunk..]) |t| crown.lower(.of(s.corners(t)));
    for (s.tris[0..s.n_trunk]) |t| {
        const poly: Polygon = .of(s.corners(t));
        crown.lower(poly.clip(.up, s.trunk_height));
        const below = poly.clip(Vec3.up.scale(-1), -s.trunk_height);
        if (below.n == 0) continue;
        // Past any side of its hexagon, widened by `trunk_lean`.
        for (0..6) |k| {
            const angle = std.math.pi / 3.0 * (@as(f32, @floatFromInt(k)) + 0.5);
            lean.lower(below.clip(.{ .x = @cos(angle), .y = 0, .z = @sin(angle) }, apothem * (1 + trunk_lean)));
        }
    }
}

/// The lowest point over each bin of a square round the trunk, infinite where
/// nothing hangs.
const Grid = struct {
    low: []f32,
    /// Bins from the trunk to each edge.
    half: i32,

    fn init(gpa: std.mem.Allocator, reach: f32) error{OutOfMemory}!Grid {
        const half = binOf(reach) + 1;
        const low = try gpa.alloc(f32, @intCast(4 * half * half));
        @memset(low, std.math.inf(f32));
        return .{ .low = low, .half = half };
    }

    fn deinit(g: Grid, gpa: std.mem.Allocator) void {
        gpa.free(g.low);
    }

    /// Lowers every bin `poly` hangs over to its lowest point there.
    fn lower(g: Grid, poly: Polygon) void {
        if (poly.n == 0) return;
        var lo = poly.p[0];
        var hi = poly.p[0];
        for (poly.p[1..poly.n]) |v| {
            lo = .{ .x = @min(lo.x, v.x), .y = @min(lo.y, v.y), .z = @min(lo.z, v.z) };
            hi = .{ .x = @max(hi.x, v.x), .y = hi.y, .z = @max(hi.z, v.z) };
        }
        const left, const right = .{ g.clamped(lo.x), g.clamped(hi.x) };
        const back, const front = .{ g.clamped(lo.z), g.clamped(hi.z) };
        var i = left;
        while (i <= right) : (i += 1) {
            // Cut only once a bin needs it.
            var column: ?Polygon = null;
            var column_low = lo.y;
            var j = back;
            while (j <= front) : (j += 1) {
                const low = &g.low[@intCast((i + g.half) * 2 * g.half + j + g.half)];
                // Most bins already have something at least as low.
                if (low.* <= column_low) continue;
                if (left == right and back == front) {
                    low.* = lo.y;
                    continue;
                }
                const x = binStart(i);
                const z = binStart(j);
                if (column == null) {
                    column = if (left == right) poly else poly.clip(.{ .x = 1, .y = 0, .z = 0 }, x).clip(.{ .x = -1, .y = 0, .z = 0 }, -(x + bin_size));
                    column_low = column.?.lowest();
                    if (low.* <= column_low) continue;
                }
                const inside = if (back == front) column.? else column.?.clip(.{ .x = 0, .y = 0, .z = 1 }, z).clip(.{ .x = 0, .y = 0, .z = -1 }, -(z + bin_size));
                low.* = @min(low.*, inside.lowest());
            }
        }
    }

    /// The bin `v` lies in along one axis; rounding may put it just outside.
    fn clamped(g: Grid, v: f32) i32 {
        return std.math.clamp(binOf(v), -g.half, g.half - 1);
    }

    /// The bins something hangs over; the caller's.
    fn lowestFirst(g: Grid, gpa: std.mem.Allocator) error{OutOfMemory}![]const Bin {
        var bins: std.ArrayListUnmanaged(Bin) = .empty;
        errdefer bins.deinit(gpa);
        for (g.low, 0..) |y, at| {
            if (y == std.math.inf(f32)) continue;
            const side = 2 * g.half;
            const k: i32 = @intCast(at);
            try bins.append(gpa, .{ .x = binStart(@divTrunc(k, side) - g.half) + bin_size / 2, .y = y, .z = binStart(@rem(k, side) - g.half) + bin_size / 2 });
        }
        std.mem.sort(Bin, bins.items, {}, struct {
            fn lower(_: void, a: Bin, b: Bin) bool {
                return a.y < b.y;
            }
        }.lower);
        return bins.toOwnedSlice(gpa);
    }
};

fn binOf(v: f32) i32 {
    return @intFromFloat(@floor(v / bin_size));
}

fn binStart(i: i32) f32 {
    return @as(f32, @floatFromInt(i)) * bin_size;
}

/// A flat convex polygon: a tri, cut by planes. A flat piece is lowest at one
/// of its corners, so a bin's lowest point is exact.
const Polygon = struct {
    /// A tri cut at the bare trunk's top, by a side of the hexagon and by the 4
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
            if ((da >= 0) != (db >= 0)) out.push(a.lerp(b, da / (da - db)));
        }
        return out;
    }

    /// Its lowest corner's height, infinite if nothing is left of it.
    fn lowest(poly: Polygon) f32 {
        var y = std.math.inf(f32);
        for (poly.p[0..poly.n]) |v| y = @min(y, v.y);
        return y;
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

test "the fixture's trees: both species, trunk first, a hexagon for a foot" {
    var per: [2]usize = @splat(0);
    for (test_data.trees) |bytes| {
        const s = try parse(testing.allocator, bytes);
        defer s.deinit(testing.allocator);
        per[@backingInt(s.species)] += 1;
        try testing.expect(s.n_foliage > 400 and s.n_foliage < s.tris.len);
        try testing.expect(s.trunk_height > 2 and s.trunk_height < s.height);
        for (s.tris[0..s.n_trunk]) |t| try testing.expectEqual(0, t.part);
        // Its foot is a hexagon with a corner on +x, as the cells' tops are.
        for (s.vertices[0..6]) |v| try testing.expectEqual(0, v.y);
        try testing.expectApproxEqAbs(1, @abs(s.vertices[0].x), 1e-5);
        // What `trees.plant` turns misfits away by.
        for (s.tris[s.n_trunk..]) |t| for (s.corners(t)) |c| try testing.expect(c.y >= s.lowest.y);
    }
    try testing.expect(per[0] >= 4 and per[1] >= 4);
}

test "undersides: no branch, needle or trunk above the bare part is lower than its bin, anywhere along its tris" {
    for (test_data.trees) |bytes| {
        const s = try parse(testing.allocator, bytes);
        defer s.deinit(testing.allocator);
        var bins: std.AutoArrayHashMapUnmanaged([2]i32, f32) = .empty;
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
    const b = test_data.trees[0];
    try testing.expectError(error.BadTree, parse(testing.allocator, b[0..8]));
    try testing.expectError(error.BadTree, parse(testing.allocator, b[0 .. b.len - 1]));
    try testing.expectError(error.BadTree, parse(testing.allocator, b[4..]));
}
