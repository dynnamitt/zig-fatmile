//! One grown tree's shape: the bytes `fl_tree` gives (`gen-ffi/src/flora.rs`,
//! which documents the format), read in place, in trunk radii with the
//! trunk's foot at the origin.
//!
//! It also gets its **underside**: over a grid of square bins seen from
//! above, the lowest point of whatever hangs over each. `trees` tests it
//! against the ground to find a tree and turn whose branches touch nothing,
//! and shrooms keep under it.
const std = @import("std");
const Aabb = @import("Aabb.zig");
const Chunk = @import("Chunk.zig");
const Hex = @import("Hex.zig");
const Vec3 = @import("vec.zig").Vec3;
const TreeShape = @This();

/// The species, in the order of flora.rs's `KINDS`.
pub const Species = enum(u8) {
    pine,
    broadleaf,
    // The young ones, of the undergrowth (`undergrowth.kinds`, same order).
    young_pine,
    crooked_pine,
    juniper,
    creeper,
    sapling,
    whip,
    bush,
    willow,
    herb,
    tuft,

    pub const first_young = 2;
    pub const count = std.enums.values(Species).len;
};

/// Its trunk and branches as tris.
pub const Wood = struct {
    vertices: []align(1) const Vec3,
    /// Each its corners, counter-clockwise from outside.
    tris: []align(1) const [3]u16,

    pub fn corners(w: Wood, t: [3]u16) [3]Vec3 {
        return .{ w.vertices[t[0]], w.vertices[t[1]], w.vertices[t[2]] };
    }
};

/// A needle, leaf or bud: a line with a width, as flora's `Card`. A leaf or
/// bud is drawn as a kite round that line which faces the camera
/// (`PropMesh.Writer.card`), a needle as a tuft of thin ones (`tuft`).
pub const Card = extern struct {
    base: Vec3,
    tip: Vec3,
    /// How wide it is at its widest; for a needle, its tuft at the tips.
    width: f32,
    part: enum(u8) { needle = 2, leaf = 3, bud = 4, _ },
    /// A needle's age: 0 for this year's.
    year: u8,
    /// A random number of its own.
    shade: u8,
    /// 1 for an old needle about to drop.
    fading: u8,

    /// How far along its line it is widest, `0..1`: a leaf or bud as flora
    /// has it, a needle's tuft at its tips.
    pub fn widest(c: Card) f32 {
        return switch (c.part) {
            .leaf => 0.4,
            .bud => 0.3,
            else => 1,
        };
    }

    /// The tuft drawn for a needle card.
    pub fn tuft(c: Card) Tuft {
        const line = c.tip.sub(c.base);
        const along = line.normalize();
        const across = along.cross(if (@abs(along.y) < 0.9) .up else .{ .x = 1, .y = 0, .z = 0 }).normalize();
        const r = c.width / 2;
        return .{
            .base = c.base,
            .line = line,
            .sides = .{ across.scale(r), along.cross(across).scale(r) },
            .own = @as(f32, @floatFromInt(c.shade)) / 256,
        };
    }

    /// Needles that all start at the card's base and open round its line,
    /// within a cone as wide as the card at its tip.
    pub const Tuft = struct {
        base: Vec3,
        line: Vec3,
        /// Two ways out from the line, square to it, as long as the cone is wide.
        sides: [2]Vec3,
        /// A random number of its own, `0..1`.
        own: f32,

        /// The tip of needle `rank`; the first few are spread as evenly as all of them.
        pub fn needle(t: Tuft, rank: usize) Vec3 {
            const n: f32 = @floatFromInt(rank + 1);
            const angle = std.math.tau * @mod(t.own + n * golden, 1);
            const out = t.sides[0].scale(@cos(angle)).add(t.sides[1].scale(@sin(angle)));
            return t.base.add(t.line.scale(1 - 0.2 * @mod(n * std.math.sqrt2, 1)))
                .add(out.scale(0.5 + 0.5 * @mod(n * golden, 1)));
        }
    };

    /// Steps of this share of a circle never line up.
    const golden = std.math.phi - 1;

    /// How far its edge may hang below its line, whichever way it is turned.
    fn hang(c: Card) f32 {
        const axis = c.tip.sub(c.base).normalize();
        return c.width / 2 * @sqrt(@max(0, 1 - axis.y * axis.y));
    }

    /// A level kite as low as it hangs whichever way it is turned. A steep one
    /// turned another way may reach past it to the side, by half its width at
    /// most: far less than the air trees are given.
    fn lowestKite(c: Card) Polygon {
        const line = c.tip.sub(c.base);
        const flat: Vec3 = .{ .x = -line.z, .y = 0, .z = line.x };
        const side = if (flat.length() > 1e-6) flat.normalize().scale(c.width / 2) else Vec3{ .x = c.width / 2, .y = 0, .z = 0 };
        const down = Vec3.up.scale(c.hang());
        const base = c.base.sub(down);
        const tip = c.tip.sub(down);
        const middle = base.lerp(tip, c.widest());
        var out: Polygon = .of(.{ middle.sub(side), tip, middle.add(side) });
        out.push(base);
        return out;
    }
};
comptime {
    std.debug.assert(@sizeOf(Card) == 32);
}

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

/// What the game changes about one plant, on top of what its seed draws
/// (`Pose` in flora.rs, which gen-ffi keeps the same: `pose.tsv`).
pub const Pose = extern struct {
    /// Times its gravity: above 1 its branches hang, and reach for the light
    /// that much less; below 0 they rise.
    droop: f32,
    /// How far its trunk leans, and how far it bends one way, then the other,
    /// in degrees, on top of its seed's.
    lean: f32,
    bend: f32,
    /// How many times it bends.
    bends: f32,
};

/// One stretch of the trunk: an upright cylinder round all of it, from `lo` up
/// to `hi` over its foot. None has no height.
pub const Section = struct { x: f32 = 0, z: f32 = 0, r: f32 = 0, lo: f32 = 0, hi: f32 = 0 };
/// How many the trunk is cut into (`sections`): enough for a bent one.
pub const n_sections = 24;

/// The parts of a tree that hang over ground, each to clear it by its own
/// measure; the fewest bins first.
pub const Hang = enum {
    /// The bare trunk, where it leans out past its hexagon by more than
    /// `trunk_lean`.
    bare,
    /// The trunk above `trunk_height`.
    leader,
    /// The branches and the foliage.
    crown,
};

species: Species,
/// All of its wood, the trunk's tris first (`n_trunk` of them), up to its
/// very tip.
near: Wood,
n_trunk: usize,
/// Its thick wood, for afar.
far: Wood,
/// Its needles or leaves, the same near and far.
cards: []align(1) const Card,
/// The underside of each part, lowest bin first; empty until `keep`.
under: std.EnumArray(Hang, []const Bin) = .initFill(&.{}),
/// Farthest from the trunk's axis, foliage turned any way, and highest.
reach: f32,
height: f32,
/// The lowest corner of anything but the trunk, foliage turned as low as it goes.
lowest: Vec3,
/// How high the bare trunk goes up over its foot.
trunk_height: f32,
/// What it was read from: `near`, `far` and `cards` are views into it.
bytes: []const u8,

const magic = "FLTR";
const version: u32 = 4;
const header_len = 44;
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
    const n_trunk: usize = Chunk.readInt(u32, bytes, 16);
    var s: TreeShape = .{
        .species = std.enums.fromInt(Species, Chunk.readInt(u32, bytes, 8)) orelse return error.BadTree,
        .near = undefined,
        .n_trunk = n_trunk,
        .far = undefined,
        .cards = undefined,
        .reach = 0,
        .height = 0,
        .lowest = .{ .x = 0, .y = std.math.inf(f32), .z = 0 },
        .trunk_height = @bitCast(Chunk.readInt(u32, bytes, 12)),
        .bytes = undefined,
    };
    try s.view(bytes);
    if (n_trunk > s.near.tris.len) return error.BadTree;
    inline for (.{ s.near, s.far }) |wood| {
        for (wood.vertices) |v| {
            s.reach = @max(s.reach, v.planDistance(.zero));
            s.height = @max(s.height, v.y);
        }
        for (wood.tris) |t| if (@max(t[0], t[1], t[2]) >= wood.vertices.len) return error.BadTree;
    }
    // The trunk's corners come first, as its tris do.
    var trunk_corners: usize = 0;
    for (s.near.tris[0..n_trunk]) |t| trunk_corners = @max(trunk_corners, @as(usize, @max(t[0], t[1], t[2])) + 1);
    for (s.near.vertices[trunk_corners..]) |v| if (v.y < s.lowest.y) {
        s.lowest = v;
    };
    for (s.cards) |c| {
        const down = Vec3.up.scale(c.hang());
        for ([_]Vec3{ c.base, c.tip }) |p| {
            s.reach = @max(s.reach, p.planDistance(.zero) + c.width / 2);
            s.height = @max(s.height, p.y);
            const low = p.sub(down);
            if (low.y < s.lowest.y) s.lowest = low;
        }
    }
    if (!(s.reach <= reach_limit) or !std.math.isFinite(s.height) or !(s.trunk_height > 0 and s.trunk_height <= s.height)) return error.BadTree;
    return s;
}

/// A copy that owns its bytes, with its underside.
/// @returns {TreeShape} free with `deinit`.
pub fn keep(s: TreeShape, gpa: std.mem.Allocator) error{OutOfMemory}!TreeShape {
    var out = s;
    const bytes = try gpa.dupe(u8, s.bytes);
    errdefer gpa.free(bytes);
    out.view(bytes) catch unreachable; // `read` saw the same bytes
    const half = binOf(s.reach) + 1;
    const n_bins: usize = @intCast(4 * half * half);
    const low = try gpa.alloc(f32, std.enums.values(Hang).len * n_bins);
    defer gpa.free(low);
    @memset(low, std.math.inf(f32));
    var grids: std.EnumArray(Hang, Grid) = undefined;
    for (&grids.values, 0..) |*g, i| g.* = .{ .low = low[i * n_bins ..][0..n_bins], .half = half };
    out.drape(&grids);
    errdefer for (out.under.values) |bins| gpa.free(bins);
    for (&out.under.values, grids.values) |*bins, g| bins.* = try g.lowestFirst(gpa);
    return out;
}

pub fn deinit(s: TreeShape, gpa: std.mem.Allocator) void {
    for (s.under.values) |bins| gpa.free(bins);
    gpa.free(s.bytes);
}

/// Points `near`, `far` and `cards` into `bytes`, as its header counts them.
fn view(s: *TreeShape, bytes: []const u8) error{BadTree}!void {
    var n: [5]usize = undefined;
    for (&n, 0..) |*count, i| {
        count.* = Chunk.readInt(u32, bytes, 20 + 4 * i);
        if (count.* > 1 << 20) return error.BadTree;
    }
    var rest = bytes[header_len..];
    s.near = .{ .vertices = try take(Vec3, &rest, n[0]), .tris = try take([3]u16, &rest, n[1]) };
    s.far = .{ .vertices = try take(Vec3, &rest, n[2]), .tris = try take([3]u16, &rest, n[3]) };
    s.cards = try take(Card, &rest, n[4]);
    if (rest.len != 0) return error.BadTree;
    s.bytes = bytes;
}

/// The next `n` `T`s of `rest`, taken off it.
fn take(comptime T: type, rest: *[]const u8, n: usize) error{BadTree}![]align(1) const T {
    const size = n * @sizeOf(T);
    if (rest.len < size) return error.BadTree;
    defer rest.* = rest.*[size..];
    return std.mem.bytesAsSlice(T, rest.*[0..size]);
}

/// The trunk's stretches, foot first, up to its very tip, past its first
/// branch. It is cut along its line, not by height, and each strays and thins as
/// much as the next: so one that runs nearly level is short, and holds little
/// but wood.
pub fn sections(s: TreeShape) [n_sections]Section {
    var last: usize = 0;
    for (s.near.tris[0..s.n_trunk]) |t| last = @max(last, t[0], t[1], t[2]);
    const tube: Tube = .{ .corners = s.near.vertices[0..@min(last + 1, s.near.vertices.len)] };
    var total: f32 = 0;
    for (1..tube.rings()) |i| total += tube.stray(i);
    var out: [n_sections]Section = @splat(.{});
    for (&out, 0..) |*section, k| {
        const from = total * (@as(f32, @floatFromInt(k)) / n_sections);
        const to = total * (@as(f32, @floatFromInt(k + 1)) / n_sections);
        var box: Aabb = .empty;
        var strayed: f32 = 0;
        for (1..tube.rings()) |i| {
            if (tube.piece(i, from - strayed, to - strayed)) |corners| for (corners) |v| {
                box = box.include(v);
            };
            strayed += tube.stray(i);
        }
        if (box.isEmpty()) continue; // no trunk at all
        const middle = box.min.lerp(box.max, 0.5);
        section.* = .{ .x = middle.x, .z = middle.z, .r = 0, .lo = box.min.y, .hi = box.max.y };
        strayed = 0;
        for (1..tube.rings()) |i| {
            if (tube.piece(i, from - strayed, to - strayed)) |corners| for (corners) |v| {
                section.r = @max(section.r, v.planDistance(middle));
            };
            strayed += tube.stray(i);
        }
    }
    return out;
}

/// The trunk's tube: rings of 6 corners, foot first, the last one a ring or the
/// single corner of the tree's tip.
const Tube = struct {
    corners: []align(1) const Vec3,

    fn rings(t: Tube) usize {
        return std.math.divCeil(usize, t.corners.len, 6) catch unreachable;
    }

    fn ring(t: Tube, i: usize) [6]Vec3 {
        var out: [6]Vec3 = undefined;
        for (&out, 0..) |*v, k| v.* = t.corners[@min(6 * i + k, t.corners.len - 1)];
        return out;
    }

    /// How far the trunk goes sideways between ring `i` and the one before, and
    /// how much thinner it gets.
    fn stray(t: Tube, i: usize) f32 {
        var middles: [2]Vec3 = @splat(.zero);
        var radii: [2]f32 = undefined;
        for (&middles, &radii, i - 1..) |*middle, *radius, at| {
            const corners = t.ring(at);
            for (corners) |v| middle.* = middle.add(v.scale(1.0 / 6.0));
            radius.* = corners[0].sub(middle.*).length();
        }
        return middles[0].planDistance(middles[1]) + @abs(radii[0] - radii[1]);
    }

    /// The corners of the wood between ring `i` and the one before, cut across
    /// where it has strayed `from` and `to` since that one; null if that is all
    /// elsewhere.
    fn piece(t: Tube, i: usize, from: f32, to: f32) ?[12]Vec3 {
        const by = t.stray(i);
        if (by < from or to < 0) return null;
        const ends: [2]f32 = if (by > 0) .{ @max(from / by, 0), @min(to / by, 1) } else .{ 0, 1 };
        var out: [12]Vec3 = undefined;
        for (t.ring(i - 1), t.ring(i), 0..) |a, b, k| {
            for (ends, 0..) |share, end| out[2 * k + end] = a.lerp(b, share);
        }
        return out;
    }
};

/// Lowers `grids` to the undersides of their parts.
fn drape(s: TreeShape, grids: *const std.EnumArray(Hang, Grid)) void {
    const crown = grids.get(.crown);
    for (s.cards) |c| crown.lower(c.lowestKite());
    for (s.near.tris[s.n_trunk..]) |t| crown.lower(.of(s.near.corners(t)));
    for (s.near.tris[0..s.n_trunk]) |t| {
        const poly: Polygon = .of(s.near.corners(t));
        grids.get(.leader).lower(poly.clip(.up, s.trunk_height));
        const below = poly.below(s.trunk_height);
        if (below.n == 0) continue;
        // Past any side of its hexagon, widened by `trunk_lean`.
        for (0..6) |k| {
            const angle = std.math.pi / 3.0 * (@as(f32, @floatFromInt(k)) + 0.5);
            grids.get(.bare).lower(below.clip(.{ .x = @cos(angle), .y = 0, .z = @sin(angle) }, apothem * (1 + trunk_lean)));
        }
    }
}

/// The lowest point over each bin of a square round the trunk, infinite where
/// nothing hangs.
const Grid = struct {
    low: []f32,
    /// Bins from the trunk to each edge.
    half: i32,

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

/// A flat convex polygon: a tri or kite, cut by planes. A flat piece is lowest at one
/// of its corners, so a bin's lowest point is exact.
const Polygon = struct {
    /// A tri cut at the bare trunk's top, by a side of the hexagon and by the 4
    /// of a bin, or a kite by the 4: 1 more corner each.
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

    /// The part of it up to height `y`.
    fn below(poly: Polygon, y: f32) Polygon {
        return poly.clip(Vec3.up.scale(-1), -y);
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
        try testing.expect(s.cards.len >= 200 and s.far.tris.len < s.near.tris.len);
        for (s.cards) |c| try testing.expectEqual(if (s.species == .pine) @as(f32, 1) else 0.4, c.widest());
        try testing.expect(s.trunk_height > 2 and s.trunk_height < s.height);
        // Its foot is a hexagon with a corner on +x, as the cells' tops are.
        for (s.near.vertices[0..6], s.far.vertices[0..6]) |v, w| {
            try testing.expectEqual(0, v.y);
            try testing.expectEqual(v, w);
        }
        try testing.expectApproxEqAbs(1, @abs(s.near.vertices[0].x), 1e-5);
        // What `trees.plant` turns misfits away by.
        for (s.near.tris[s.n_trunk..]) |t| for (s.near.corners(t)) |c| try testing.expect(c.y >= s.lowest.y);
        for (s.cards) |c| for (facing(c, .{ .x = 3, .y = 1, .z = -2 })) |p| try testing.expect(p.y >= s.lowest.y - 1e-4);
        if (s.species == .pine) for (s.cards) |c| for (0..20) |rank| {
            const tip = c.tuft().needle(rank);
            try testing.expect(tip.y >= s.lowest.y - 1e-4);
            // Within the tuft's cone.
            const along = c.tip.sub(c.base).normalize();
            const d = tip.sub(c.base);
            try testing.expect(d.sub(along.scale(d.dot(along))).length() <= c.width / 2 + 1e-4);
            try testing.expect(d.dot(along) <= c.tip.sub(c.base).length() + 1e-4);
        };
    }
    try testing.expect(per[0] >= 4 and per[1] >= 4);
}

test "undersides: no branch, needle or trunk above the bare part is lower than its bin, anywhere along its tris" {
    for (test_data.trees) |bytes| {
        const s = try parse(testing.allocator, bytes);
        defer s.deinit(testing.allocator);
        var bins: std.AutoArrayHashMapUnmanaged([2]i32, f32) = .empty;
        defer bins.deinit(testing.allocator);
        const crown = s.under.get(.crown);
        for (crown, 0..) |b, i| {
            if (i > 0) try testing.expect(b.y >= crown[i - 1].y);
            try bins.put(testing.allocator, .{ binOf(b.x), binOf(b.z) }, b.y);
        }
        for (s.under.get(.leader)) |b| {
            const low = try bins.getOrPutValue(testing.allocator, .{ binOf(b.x), binOf(b.z) }, b.y);
            low.value_ptr.* = @min(low.value_ptr.*, b.y);
        }
        for (0..s.near.tris.len + 2 * s.cards.len) |i| {
            // Wood, then foliage: its kite, both halves and all.
            const c = if (i < s.near.tris.len) s.near.corners(s.near.tris[i]) else half: {
                const at = i - s.near.tris.len;
                const kite = s.cards[at / 2].lowestKite();
                break :half .{ kite.p[0], kite.p[1 + at % 2], kite.p[(2 + at % 2) % kite.n] };
            };
            for ([_][2]f32{ .{ 0.3, 0.3 }, .{ 0.05, 0.9 }, .{ 0.5, 0.02 }, .{ 0.1, 0.1 } }) |w| {
                const p = c[0].add(c[1].sub(c[0]).scale(w[0])).add(c[2].sub(c[0]).scale(w[1]));
                if (i < s.n_trunk and p.y < s.trunk_height) continue;
                const y = bins.get(.{ binOf(p.x), binOf(p.z) }) orelse continue; // on a bin's very edge
                try testing.expect(p.y >= y - 1e-4);
            }
        }
    }
}

test "the trunk's stretches: all of it is in one, up to its tip, the first round its foot" {
    for (test_data.trees) |bytes| {
        const s = try parse(testing.allocator, bytes);
        defer s.deinit(testing.allocator);
        const trunk = s.sections();
        try testing.expect(trunk[0].lo == 0 and trunk[0].r >= 1 and trunk[0].r < 1.5);
        try testing.expect(trunk[n_sections - 1].hi > s.trunk_height);
        for (s.near.tris[0..s.n_trunk]) |t| for (s.near.corners(t)) |v| {
            for (trunk) |at| {
                if (v.y >= at.lo - 1e-3 and v.y <= at.hi + 1e-3 and std.math.hypot(v.x - at.x, v.z - at.z) <= at.r + 1e-3) break;
            } else return error.TrunkOutside;
        };
    }
}

test "stretches of a trunk that bends over hold little but wood" {
    // Straight up, over in a quarter circle, then level.
    const n = 12;
    var corners: [6 * n]Vec3 = undefined;
    var tris: [2 * 6 * (n - 1)][3]u16 = undefined;
    for (0..n) |i| {
        const over = std.math.pi / 2.0 * std.math.clamp((@as(f32, @floatFromInt(i)) - 1) / (n - 3), 0, 1);
        const middle: Vec3 = switch (i) {
            0 => .zero,
            n - 1 => .{ .x = 12, .y = 8, .z = 0 },
            else => .{ .x = 4 - 4 * @cos(over), .y = 4 + 4 * @sin(over), .z = 0 },
        };
        for (0..6) |k| {
            const a = std.math.tau / 6.0 * @as(f32, @floatFromInt(k));
            corners[6 * i + k] = middle.add(.{ .x = @cos(a) * @cos(over), .y = -@cos(a) * @sin(over), .z = @sin(a) });
            if (i == 0) continue;
            const at: u16 = @intCast(6 * (i - 1) + k);
            const beside: u16 = @intCast(6 * (i - 1) + (k + 1) % 6);
            tris[2 * (6 * (i - 1) + k)] = .{ at, at + 6, beside };
            tris[2 * (6 * (i - 1) + k) + 1] = .{ beside, at + 6, beside + 6 };
        }
    }
    var s: TreeShape = undefined;
    s.near = .{ .vertices = &corners, .tris = &tris };
    s.n_trunk = tris.len;
    const trunk = s.sections();
    // By height alone the last one would be 5 across; now half a stretch over the wood.
    for (trunk) |at| try testing.expect(at.r <= 1 + 12.0 / @as(f32, n_sections) / 2.0 + 0.01);
    try testing.expectApproxEqAbs(12, trunk[n_sections - 1].x + trunk[n_sections - 1].r, 0.7);
}

/// A card's tip and widest corners, seen from the way of `eye`.
fn facing(c: Card, eye: Vec3) [3]Vec3 {
    const side = c.tip.sub(c.base).cross(eye).normalize().scale(c.width / 2);
    const middle = c.base.lerp(c.tip, c.widest());
    return .{ middle.sub(side), middle.add(side), c.tip };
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

test "a pose is laid out as flora.rs reads it" {
    var lines = std.mem.tokenizeScalar(u8, test_data.pose_table, '\n');
    inline for (@typeInfo(Pose).@"struct".field_names) |name| {
        const at = std.fmt.comptimePrint("{s}\t{d}", .{ name, @offsetOf(Pose, name) });
        try testing.expectEqualStrings(at, lines.next().?);
    }
    try testing.expectEqual(null, lines.next());
}

test "the species are gen-ffi's, in its order" {
    var lines = std.mem.tokenizeScalar(u8, test_data.species_table, '\n');
    for (std.enums.values(Species)) |s| {
        var fields = std.mem.splitScalar(u8, lines.next().?, '\t');
        try testing.expectEqualStrings(@tagName(s), fields.next().?);
    }
    try testing.expectEqual(null, lines.next());
}
