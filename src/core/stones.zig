//! Where stones lie: scattered over a chunk's terrain tris, in clusters.
//!
//! A third noise (`Settings.noise`, the game's own `Fbm`; the terrain's two
//! are apicult's), sampled at each tri's centroid, sets how many stones the
//! tri gets: none below the first of `Settings.levels`, rising to
//! `max_per_tri` at the second. A random factor rounds the fraction left
//! over up or down, so cluster edges fray instead of stepping. The stones
//! of a tri share its area: the more of them, the smaller each,
//! `reach = fill · √(area / (n·π))`, varied by `jitter` and capped by
//! `max_reach` and `max_fit`. Each lands at a random spot where it lies
//! wholly inside its tri (drawn from the tri shrunk round its incentre by the
//! stone's reach), clear of the tri's other stones, so stones never overlap
//! or reach into a neighbour tri.
//!
//! Every random draw is seeded from `Settings.seed` and the tri (its cell and
//! its index in the cell's `tri_sequence`), so a chunk built again gives the
//! same stones. Tris steeper than `max_slope` get none, nor do tris touching
//! a cell with a stored edit: digging clears the stones round a cell for good,
//! with nothing stored but the edit.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const ChunkMesh = @import("ChunkMesh.zig");
const Fbm = @import("Fbm.zig");
const Hex = @import("Hex.zig");
const Stone = @import("Stone.zig");
const Vec3 = @import("vec.zig").Vec3;
const world = @import("world.zig");

pub const Settings = struct {
    /// Seeds every random draw.
    seed: u32 = world.stone_seed,
    /// How many stones a tri gets, by its centroid.
    noise: Fbm = .{ .seed = world.stone_seed, .scale = 16 },
    /// Hex size of the terrain (centre to corner), to find the cells a tri touches.
    hex_size: f32 = world.hex_size,
    /// Most stones on one tri, where the noise is at or past `levels[1]`.
    max_per_tri: u32 = 8,
    /// Noise levels, mapped to `0..1`: none below the first, `max_per_tri`
    /// from the second. Fbm seldom strays far from the middle, so they sit
    /// near it.
    levels: [2]f32 = .{ 0.52, 0.72 },
    /// How much of a tri its stones fill: the size formula's factor.
    fill: f32 = 0.7,
    /// Each stone's reach varies by up to this fraction, up or down.
    jitter: f32 = 0.3,
    /// Smaller stones are dropped.
    min_reach: f32 = 0.08,
    /// No huge rocks: larger stones are cut down to this.
    max_reach: f32 = 0.6,
    /// Nor past this fraction of their tri's inradius, so every stone fits
    /// with room to move.
    max_fit: f32 = 0.85,
    /// Steepest tri that gets stones, in degrees from level.
    max_slope: f32 = 45,
    /// Most a stone is stretched along one axis before it's scaled to its reach.
    max_stretch: f32 = 1.6,
    /// Top height, as a fraction of the reach.
    height: [2]f32 = .{ 0.35, 0.7 },
    /// Top outline, as a fraction of the base's.
    inset: [2]f32 = .{ 0.55, 0.75 },
    /// Light on a stone, as a fraction: each differs a little.
    shade: [2]f32 = .{ 0.85, 1 },
    /// Clear ground between two stones of a tri, in metres.
    spacing: f32 = 0.04,
    /// Tries at a shape, and at a spot, per stone before it is dropped.
    attempts: u32 = 12,
};

/// How far each corner's angle strays from a regular hexagon's, in radians.
const angle_jitter: f32 = 0.18;
/// How far each corner's distance strays, as a fraction of the reach.
const reach_jitter: f32 = 0.2;
/// Smallest difference between two side lengths, as a fraction of the reach.
const min_side_difference: f32 = 0.02;

/// Appends chunk `chunk`'s stones to `out`, cell by cell and tri by tri.
/// @param edited {anytype} has `fn edited(Hex) bool`: whether a cell has a
///   stored edit (`Edits`). Tris touching one get no stones.
pub fn forChunk(s: Settings, chunk: Chunk, edited: anytype, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Stone)) error{OutOfMemory}!void {
    for (chunk.cells, 0..) |cell, i| {
        for (chunk.cellTris(i), 0..) |t, k| {
            if (touchesEdit(s, t, edited)) continue;
            try forTri(s, t, cell.hex(), @intCast(k), gpa, out);
        }
    }
}

/// Whether a tri touches a cell `edited` names. A tri touches the cell each
/// of its vertices lies in: a face's centre lies in its cell, and a rim
/// corner in its cell's full hexagon too, since a cell's face is smaller than
/// its hexagon (apicult's `max_radius_ratio` < 1).
/// @param edited {anytype} has `fn edited(Hex) bool`.
pub fn touchesEdit(s: Settings, t: Chunk.Tri, edited: anytype) bool {
    for ([_]Vec3{ t.a, t.b, t.c }) |v| {
        if (edited.edited(Hex.fromWorld(v.x, v.z, s.hex_size))) return true;
    }
    return false;
}

/// Appends the stones of one tri to `out`.
/// @param cell {Hex} the cell owning the tri.
/// @param index {u8} its index in the cell's `tri_sequence`.
pub fn forTri(s: Settings, t: Chunk.Tri, cell: Hex, index: u8, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Stone)) error{OutOfMemory}!void {
    const up = ChunkMesh.upFacing(t);
    if (up.normal.y < @cos(std.math.degreesToRadians(s.max_slope))) return;
    const a = up.tri.a;
    const b = up.tri.b;
    const c = up.tri.c;
    const area = b.sub(a).cross(c.sub(a)).length() / 2;
    if (!(area > 0)) return;
    // The incircle: a stone's centre must be its reach from every edge,
    // which leaves the tri shrunk round its incentre by `1 - reach / inradius`.
    const la = b.sub(c).length();
    const lb = c.sub(a).length();
    const lc = a.sub(b).length();
    const perimeter = la + lb + lc;
    const inradius = 2 * area / perimeter;
    // Too thin for the smallest stone.
    if (s.max_fit * inradius < s.min_reach) return;
    const incenter = a.scale(la).add(b.scale(lb)).add(c.scale(lc)).scale(1 / perimeter);

    const mid = a.add(b).add(c).scale(1.0 / 3.0);
    const level = (s.noise.sample(mid.x, mid.z) + 1) / 2;
    const density = std.math.clamp((level - s.levels[0]) / (s.levels[1] - s.levels[0]), 0, 1);
    var rng = Rng.init(s.seed, cell, index);
    const n: u32 = @intFromFloat(density * @as(f32, @floatFromInt(s.max_per_tri)) + rng.unit());
    if (n == 0) return;
    const share = s.fill * @sqrt(area / (@as(f32, @floatFromInt(n)) * std.math.pi));

    // The tri's plane: `e1`, `e2` and `up` form a right-handed frame, so a
    // rising angle in (e1, e2) turns counter-clockwise round `up`.
    const e1 = b.sub(a).normalize();
    const e2 = up.normal.cross(e1);
    const first = out.items.len;
    for (0..n) |_| {
        const reach = @min(s.max_reach, s.max_fit * inradius, share * (1 + s.jitter * (2 * rng.unit() - 1)));
        if (reach < s.min_reach) continue;
        const flat = shape(s, &rng) orelse continue;
        const height = reach * rng.range(s.height);
        const inset = rng.range(s.inset);
        const shade = rng.range(s.shade);
        const k = 1 - reach / inradius;
        const ka = incenter.add(a.sub(incenter).scale(k));
        const kb = incenter.add(b.sub(incenter).scale(k));
        const kc = incenter.add(c.sub(incenter).scale(k));
        for (0..s.attempts) |_| {
            // Uniform in the shrunk tri: fold the unit square's far half back.
            var u = rng.unit();
            var v = rng.unit();
            if (u + v > 1) {
                u = 1 - u;
                v = 1 - v;
            }
            const p = ka.add(kb.sub(ka).scale(u)).add(kc.sub(ka).scale(v));
            if (!clearOf(out.items[first..], p, reach, s.spacing)) continue;
            var outline: [6]Vec3 = undefined;
            for (&outline, flat) |*o, f| o.* = e1.scale(f[0] * reach).add(e2.scale(f[1] * reach));
            try out.append(gpa, .{
                .cell = cell,
                .tri = index,
                .center = p,
                .up = up.normal,
                .outline = outline,
                .reach = reach,
                .height = height,
                .inset = inset,
                .shade = shade,
            });
            break;
        }
    }
}

fn clearOf(placed: []const Stone, p: Vec3, reach: f32, spacing: f32) bool {
    for (placed) |o| {
        if (p.sub(o.center).length() < reach + o.reach + spacing) return false;
    }
    return true;
}

/// A random base outline for a stone of reach 1, in its plane's (e1, e2)
/// axes: convex, counter-clockwise, six different side lengths, its
/// farthest corner exactly 1 out. Null if `attempts` tries found none.
fn shape(s: Settings, rng: *Rng) ?[6][2]f32 {
    const stretch = rng.range(.{ 1, s.max_stretch });
    const axis_angle = rng.range(.{ 0, std.math.tau });
    const axis: [2]f32 = .{ @cos(axis_angle), @sin(axis_angle) };
    const turn = rng.range(.{ 0, std.math.tau });
    for (0..s.attempts) |_| {
        var o: [6][2]f32 = undefined;
        var far: f32 = 0;
        for (&o, 0..) |*p, i| {
            const angle = turn + std.math.pi / 3.0 * @as(f32, @floatFromInt(i)) + rng.range(.{ -angle_jitter, angle_jitter });
            const r = rng.range(.{ 1 - reach_jitter, 1 + reach_jitter });
            const x = @cos(angle) * r;
            const y = @sin(angle) * r;
            // Stretch along `axis`.
            const along = (stretch - 1) * (x * axis[0] + y * axis[1]);
            p.* = .{ x + along * axis[0], y + along * axis[1] };
            far = @max(far, @sqrt(p[0] * p[0] + p[1] * p[1]));
        }
        for (&o) |*p| p.* = .{ p[0] / far, p[1] / far };
        if (isConvex(o) and sidesDiffer(o, min_side_difference)) return o;
    }
    return null;
}

/// Whether each corner turns counter-clockwise (left), so the outline is convex.
fn isConvex(o: [6][2]f32) bool {
    for (0..6) |i| {
        const a = o[i];
        const b = o[(i + 1) % 6];
        const c = o[(i + 2) % 6];
        if ((b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0]) <= 0) return false;
    }
    return true;
}

/// Whether no two sides are within `min` of the same length.
fn sidesDiffer(o: [6][2]f32, min: f32) bool {
    var sides: [6]f32 = undefined;
    for (&sides, 0..) |*l, i| {
        const a = o[i];
        const b = o[(i + 1) % 6];
        l.* = @sqrt((b[0] - a[0]) * (b[0] - a[0]) + (b[1] - a[1]) * (b[1] - a[1]));
    }
    for (0..6) |i| for (i + 1..6) |j| {
        if (@abs(sides[i] - sides[j]) < min) return false;
    };
    return true;
}

/// The random factor of one tri: a SplitMix64 stream seeded from the
/// settings' seed and the tri's cell and index alone.
const Rng = struct {
    inner: std.Random.SplitMix64,

    fn init(seed: u32, cell: Hex, index: u8) Rng {
        const key = [_]i32{ cell.q, cell.r, index };
        return .{ .inner = .init(std.hash.Wyhash.hash(seed, std.mem.asBytes(&key))) };
    }

    /// Uniform in `0..1`, 1 excluded.
    fn unit(r: *Rng) f32 {
        return @as(f32, @floatFromInt(r.inner.next() >> 40)) / (1 << 24);
    }

    fn range(r: *Rng, lo_hi: [2]f32) f32 {
        return lo_hi[0] + (lo_hi[1] - lo_hi[0]) * r.unit();
    }
};

const testing = std.testing;

/// A tri's edge, for the tests' check that a stone lies inside its tri: a
/// point on it, and the unit direction across it into the tri, in its plane.
const Edge = struct { at: Vec3, inward: Vec3 };

fn edgesOf(tri: [3]Vec3) [3]Edge {
    var out: [3]Edge = undefined;
    for (&out, 0..) |*e, i| {
        const e0 = tri[i];
        const along = tri[(i + 1) % 3].sub(e0);
        const to_opposite = tri[(i + 2) % 3].sub(e0);
        e.* = .{ .at = e0, .inward = to_opposite.sub(along.scale(to_opposite.dot(along) / along.dot(along))).normalize() };
    }
    return out;
}

/// Whether `p`, in the tri's plane, is inside it and at least `d` from
/// each of its `edges`.
fn insideBy(edges: [3]Edge, p: Vec3, d: f32) bool {
    for (edges) |e| {
        if (p.sub(e.at).dot(e.inward) < d) return false;
    }
    return true;
}
const test_data = @import("test_data.zig");

const NoEdits = struct {
    pub fn edited(_: NoEdits, _: Hex) bool {
        return false;
    }
};

fn fixtureStones(edited: anytype) !std.ArrayListUnmanaged(Stone) {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var out: std.ArrayListUnmanaged(Stone) = .empty;
    errdefer out.deinit(testing.allocator);
    try forChunk(.{}, chunk, edited, testing.allocator, &out);
    return out;
}

test "shapes: convex hexagons, counter-clockwise, six different sides, reach 1" {
    const s: Settings = .{};
    var made: usize = 0;
    for (0..500) |i| {
        var rng = Rng.init(7, .{ .q = @intCast(i), .r = 0 }, 0);
        const o = shape(s, &rng) orelse continue;
        made += 1;
        try testing.expect(isConvex(o) and sidesDiffer(o, min_side_difference));
        var far: f32 = 0;
        for (o) |p| far = @max(far, @sqrt(p[0] * p[0] + p[1] * p[1]));
        try testing.expectApproxEqAbs(1, far, 1e-5);
    }
    try testing.expect(made > 480);
}

test "every stone lies inside its tri, on it, and clear of the others" {
    var stones = try fixtureStones(NoEdits{});
    defer stones.deinit(testing.allocator);
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const s: Settings = .{};
    try testing.expect(stones.items.len > 100);
    for (stones.items, 0..) |st, i| {
        const cell_index = for (chunk.cells, 0..) |c, ci| {
            if (c.hex().eql(st.cell)) break ci;
        } else return error.NoSuchCell;
        const up = ChunkMesh.upFacing(chunk.cellTris(cell_index)[st.tri]);
        const tri = [3]Vec3{ up.tri.a, up.tri.b, up.tri.c };
        try testing.expect(insideBy(edgesOf(tri), st.center, st.reach * 0.999));
        // On the tri's plane, its axis the tri's normal.
        try testing.expectApproxEqAbs(0, st.center.sub(tri[0]).dot(up.normal), 1e-3);
        try testing.expectApproxEqAbs(1, st.up.dot(up.normal), 1e-5);
        try testing.expect(st.reach >= s.min_reach and st.reach <= s.max_reach);
        var far: f32 = 0;
        for (st.outline, 0..) |o, k| {
            far = @max(far, o.length());
            try testing.expectApproxEqAbs(0, o.dot(st.up), 1e-4); // in the plane
            // Counter-clockwise round `up`.
            try testing.expect(o.cross(st.outline[(k + 1) % 6]).dot(st.up) > 0);
        }
        try testing.expectApproxEqAbs(st.reach, far, 1e-4);
        for (stones.items[i + 1 ..]) |other| {
            if (other.cell.eql(st.cell) and other.tri == st.tri) {
                try testing.expect(st.center.sub(other.center).length() >= st.reach + other.reach + s.spacing - 1e-4);
            }
        }
    }
}

test "stones cluster: many tris have none, some hold several, on faces and gaps" {
    var stones = try fixtureStones(NoEdits{});
    defer stones.deinit(testing.allocator);
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var per_tri = std.AutoHashMap([2]i32, u32).init(testing.allocator);
    defer per_tri.deinit();
    var on_face: usize = 0;
    for (stones.items) |st| {
        const gop = try per_tri.getOrPut(.{ st.cell.q * 100 + st.cell.r, st.tri });
        gop.value_ptr.* = if (gop.found_existing) gop.value_ptr.* + 1 else 1;
        if (st.tri < Chunk.face_tris) on_face += 1;
    }
    const tris: f32 = @floatFromInt(chunk.tris.len);
    const covered = @as(f32, @floatFromInt(per_tri.count())) / tris;
    try testing.expect(covered > 0.05 and covered < 0.6);
    var most: u32 = 0;
    var it = per_tri.valueIterator();
    while (it.next()) |n| most = @max(most, n.*);
    try testing.expect(most >= 3);
    try testing.expect(on_face > 0 and on_face < stones.items.len);
}

test "the same chunk gives the same stones" {
    var a = try fixtureStones(NoEdits{});
    defer a.deinit(testing.allocator);
    var b = try fixtureStones(NoEdits{});
    defer b.deinit(testing.allocator);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a.items), std.mem.sliceAsBytes(b.items));
}

test "no stones on tris touching an edited cell, and the rest are unchanged" {
    var all = try fixtureStones(NoEdits{});
    defer all.deinit(testing.allocator);
    const dug = all.items[0].cell;
    const OneEdit = struct {
        cell: Hex,
        pub fn edited(e: @This(), h: Hex) bool {
            return h.eql(e.cell);
        }
    };
    var some = try fixtureStones(OneEdit{ .cell = dug });
    defer some.deinit(testing.allocator);
    try testing.expect(some.items.len < all.items.len);
    for (some.items) |st| {
        try testing.expect(!st.cell.eql(dug));
        // Kept stones are the ones from before.
        for (all.items) |o| {
            if (std.meta.eql(o, st)) break;
        } else return error.StoneChanged;
    }
    // Every dropped stone's tri touches the dug cell.
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    for (all.items) |st| {
        for (some.items) |o| {
            if (std.meta.eql(o, st)) break;
        } else {
            const ci = for (chunk.cells, 0..) |c, i| {
                if (c.hex().eql(st.cell)) break i;
            } else unreachable;
            try testing.expect(touchesEdit(.{}, chunk.cellTris(ci)[st.tri], OneEdit{ .cell = dug }));
        }
    }
}

test "every tri touches its own cell, and only it or its neighbours" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const s: Settings = .{};
    for (chunk.cells, 0..) |cell, i| {
        for (chunk.cellTris(i)) |t| {
            var own = false;
            for ([_]Vec3{ t.a, t.b, t.c }) |v| {
                const h = Hex.fromWorld(v.x, v.z, s.hex_size);
                own = own or h.eql(cell.hex());
                try testing.expect(h.distance(cell.hex()) <= 1);
            }
            try testing.expect(own);
        }
    }
}
