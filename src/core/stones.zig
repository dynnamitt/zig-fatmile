//! Where stones lie: in clusters over a chunk's terrain, part by part.
//!
//! A cell's `tri_sequence` makes `parts_per_cell` parts (`Part`), each a flat
//! convex polygon: its hex top, its 3 gap quads and its 2 junction tris.
//! Placement depends on a part's area and outline alone, never on how many
//! tris it is cut into.
//!
//! A third noise (`Settings.noise`, the game's own `Fbm`; the terrain's two
//! are apicult's), sampled at a part's centroid, sets how much of the part
//! its stones' bases cover: none below the first of `Settings.levels`,
//! rising to `max_cover` at the second. Stones are added until they cover
//! that much, or until `attempts` tries in a row fail, so the stones per m²
//! follow one rule everywhere: a big hex top gets more stones, not bigger
//! ones. Each stone's reach is drawn from one mix between `min_reach` and
//! `max_reach`, leaning to small stones (`small_bias`); one that doesn't fit
//! is tried once more a `size_step` smaller, so small parts get small stones
//! because only those fit. A stone lies wholly inside its part (its centre
//! at least its reach from every edge), and keeps clear of the part's other
//! stones by both reaches plus the larger of the two stones' own `margin`s,
//! drawn up to `max_margin`. With odds `clump` a new stone is drawn just
//! clear of one already in its part, otherwise anywhere in it: tight groups
//! with open ground between them.
//!
//! Every random draw is seeded from `Settings.seed` and the part (its cell
//! and its index), so a chunk built again gives the same stones. Parts
//! steeper than `max_slope` get none, nor do parts touching a cell with a
//! stored edit: digging clears the stones round a cell for good, with
//! nothing stored but the edit (`clearedBy` names the ones a dig clears).
const std = @import("std");
const Chunk = @import("Chunk.zig");
const Fbm = @import("Fbm.zig");
const Hex = @import("Hex.zig");
const Stone = @import("Stone.zig");
const Terrain = @import("Terrain.zig");
const Vec3 = @import("vec.zig").Vec3;
const world = @import("world.zig");

pub const Settings = struct {
    /// Seeds every random draw.
    seed: u32 = world.stone_seed,
    /// How much of a part its stones cover, by its centroid.
    noise: Fbm = .{ .seed = world.stone_seed, .scale = 16 },
    /// Hex size of the terrain (centre to corner), to find the cells a part touches.
    hex_size: f32 = world.hex_size,
    /// Noise levels, mapped to `0..1`: no stones below the first,
    /// `max_cover` from the second. Fbm seldom strays far from the middle,
    /// so they sit near it.
    levels: [2]f32 = .{ 0.52, 0.72 },
    /// Most of a part's area its stones' bases cover.
    max_cover: f32 = 0.06,
    /// Smallest stones.
    min_reach: f32 = 0.08,
    /// No huge rocks.
    max_reach: f32 = 0.6,
    /// How far the size mix leans to small stones: a reach is
    /// `min_reach · (max_reach / min_reach)^(u^small_bias)`, `u` uniform in `0..1`.
    small_bias: f32 = 2,
    /// A stone that doesn't fit is tried once more at this fraction of its reach.
    size_step: f32 = 0.6,
    /// Most clear ground a stone keeps round it, in metres; each draws its own.
    max_margin: f32 = 0.15,
    /// Odds that a new stone is drawn just clear of one already in its part.
    clump: f32 = 0.6,
    /// Steepest part that gets stones, in degrees from level.
    max_slope: f32 = 45,
    /// Most a stone is stretched along one axis before it's scaled to its reach.
    max_stretch: f32 = 1.6,
    /// Top height, as a fraction of the reach.
    height: [2]f32 = .{ 0.35, 0.7 },
    /// Top outline, as a fraction of the base's.
    inset: [2]f32 = .{ 0.55, 0.75 },
    /// Light on a stone, as a fraction: each differs a little.
    shade: [2]f32 = .{ 0.85, 1 },
    /// Failed tries in a row before a part takes no more stones; also tries
    /// at a shape before a stone is dropped.
    attempts: u32 = 12,
};

/// How far each corner's angle strays from a regular hexagon's, in radians.
const angle_jitter: f32 = 0.18;
/// How far each corner's distance strays, as a fraction of the reach.
const reach_jitter: f32 = 0.2;
/// Smallest difference between two side lengths, as a fraction of the reach.
const min_side_difference: f32 = 0.02;
/// Slack on a clumped stone's distance, in metres, so rounding never makes
/// it touch the stone it was drawn beside.
const clump_slack: f32 = 1e-3;

/// Parts in a cell's `tri_sequence`: its hex top, 3 gap quads, 2 junctions.
pub const parts_per_cell = 6;

/// One part of a cell's ground: a flat convex polygon, its corners
/// counter-clockwise seen from above. A gap quad is flat because its two
/// long sides are facing sides of two level hex tops, which are parallel.
pub const Part = struct {
    corners: [6]Vec3,
    /// Corners in use: 6, 4 or 3.
    n: u8,

    pub const Kind = enum { top, quad, junction };

    /// What part `index` of a cell is: 0 its top, 1–3 its gap quads, 4–5 its junctions.
    pub fn kind(index: u8) Kind {
        return switch (index) {
            0 => .top,
            1...3 => .quad,
            else => .junction,
        };
    }

    /// Part `index` (below `parts_per_cell`) of a cell's `tri_sequence` `tris`.
    pub fn of(tris: []align(1) const Chunk.Tri, index: u8) Part {
        std.debug.assert(tris.len == Chunk.tri_sequence and index < parts_per_cell);
        var p: Part = .{ .corners = undefined, .n = undefined };
        switch (kind(index)) {
            .top => {
                // Face tris are (centre, corner, next corner).
                p.n = 6;
                for (tris[0..Chunk.face_tris], &p.corners) |t, *c| c.* = t.b;
            },
            .quad => {
                // A quad's tris are `[a,b,c], [a,c,d]`.
                const t = tris[Chunk.face_tris + 2 * @as(usize, index - 1) ..];
                p.n = 4;
                p.corners[0..4].* = .{ t[0].a, t[0].b, t[0].c, t[1].c };
            },
            .junction => {
                const t = tris[Chunk.face_tris + Chunk.quad_tris + @as(usize, index - 4)];
                p.n = 3;
                p.corners[0..3].* = .{ t.a, t.b, t.c };
            },
        }
        if (p.areaVector().y < 0) std.mem.reverse(Vec3, p.corners[0..p.n]);
        return p;
    }

    pub fn slice(p: *const Part) []const Vec3 {
        return p.corners[0..p.n];
    }

    /// The centre of its area.
    pub fn centroid(p: *const Part) Vec3 {
        const c = p.slice();
        var sum = Vec3.zero;
        var area: f32 = 0;
        for (1..c.len - 1) |i| {
            const a = c[i].sub(c[0]).cross(c[i + 1].sub(c[0])).length();
            sum = sum.add(c[0].add(c[i]).add(c[i + 1]).scale(a / 3));
            area += a;
        }
        return sum.scale(1 / area);
    }

    /// Along the part's normal, twice its area (Newell's method).
    fn areaVector(p: *const Part) Vec3 {
        const c = p.slice();
        var sum = Vec3.zero;
        for (1..c.len - 1) |i| sum = sum.add(c[i].sub(c[0]).cross(c[i + 1].sub(c[0])));
        return sum;
    }
};

/// Appends chunk `chunk`'s stones to `out`, cell by cell and part by part.
/// @param edited {anytype} has `fn edited(Hex) bool`: whether a cell has a
///   stored edit (`Edits`). Parts touching one get no stones.
pub fn forChunk(s: Settings, chunk: Chunk, edited: anytype, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Stone)) error{OutOfMemory}!void {
    for (chunk.cells, 0..) |cell, i| {
        const tris = chunk.cellTris(i);
        for (0..parts_per_cell) |k| {
            const part: Part = .of(tris, @intCast(k));
            if (touchesEdit(s, part, edited)) continue;
            try forPart(s, part, cell.hex(), @intCast(k), gpa, out);
        }
    }
}

/// Whether a part touches a cell `edited` names. A part touches the cell
/// each of its corners lies in: a top's corners lie in its own cell, since
/// a cell's top is smaller than its hexagon (apicult's `max_radius_ratio` < 1).
/// @param edited {anytype} has `fn edited(Hex) bool`.
pub fn touchesEdit(s: Settings, part: Part, edited: anytype) bool {
    for (part.slice()) |v| {
        if (edited.edited(Hex.fromWorld(v.x, v.z, s.hex_size))) return true;
    }
    return false;
}

/// Whether a dig of `cell` clears `stone`: whether its part touches `cell`,
/// the rule `forChunk` skips parts by, so a dug chunk keeps just the stones
/// a fresh build would place.
/// @param terrain {*const Terrain} holds the stone's cell; a stone of a cell
///   that isn't loaded is kept.
pub fn clearedBy(s: Settings, terrain: *const Terrain, cell: Hex, stone: Stone) bool {
    // Only a cell or its neighbours own parts touching it.
    if (stone.cell.distance(cell) > 1) return false;
    const tris = terrain.cellTris(stone.cell) orelse return false;
    return touchesEdit(s, Part.of(tris, stone.part), OneCell{ .cell = cell });
}

const OneCell = struct {
    cell: Hex,
    pub fn edited(c: OneCell, h: Hex) bool {
        return h.eql(c.cell);
    }
};

/// How much of `part` its stones' bases cover, by the noise at its centroid.
/// @returns {f32} in `0..max_cover`.
pub fn cover(s: Settings, part: Part) f32 {
    const mid = part.centroid();
    const level = (s.noise.sample(mid.x, mid.z) + 1) / 2;
    return std.math.clamp((level - s.levels[0]) / (s.levels[1] - s.levels[0]), 0, 1) * s.max_cover;
}

/// Appends the stones of one part to `out`.
/// @param cell {Hex} the cell owning the part.
/// @param index {u8} its index in the cell (`Part.of`).
pub fn forPart(s: Settings, part: Part, cell: Hex, index: u8, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Stone)) error{OutOfMemory}!void {
    const c = part.slice();
    const area_vector = part.areaVector();
    const area = area_vector.length() / 2;
    if (!(area > 0)) return;
    const up = area_vector.normalize();
    if (up.y < @cos(std.math.degreesToRadians(s.max_slope))) return;

    // Each edge's unit normal into the part, and the perimeter.
    var inward: [6]Vec3 = undefined;
    var perimeter: f32 = 0;
    for (c, 0..) |a, i| {
        const along = c[(i + 1) % c.len].sub(a);
        perimeter += along.length();
        inward[i] = up.cross(along).normalize();
    }
    // No circle wider than `2·area / perimeter` fits in a convex polygon.
    if (2 * area / perimeter < s.min_reach) return;

    const target = cover(s, part) * area;
    if (!(target > 0)) return;
    // A fan from the first corner: its tris' areas, running.
    var fan: [4]f32 = undefined;
    var running: f32 = 0;
    for (1..c.len - 1) |i| {
        running += c[i].sub(c[0]).cross(c[i + 1].sub(c[0])).length() / 2;
        fan[i - 1] = running;
    }

    // The part's plane: `e1`, `e2` and `up` form a right-handed frame, so a
    // rising angle in (e1, e2) turns counter-clockwise round `up`.
    const e1 = c[1].sub(c[0]).normalize();
    const e2 = up.cross(e1);
    var rng = Rng.init(s.seed, cell, index);
    const first = out.items.len;
    var covered: f32 = 0;
    var fails: u32 = 0;
    const log_span = @log(s.max_reach / s.min_reach);
    while (covered < target and fails < s.attempts) {
        const drawn = s.min_reach * @exp(log_span * std.math.pow(f32, rng.unit(), s.small_bias));
        const margin = rng.range(.{ 0, s.max_margin });
        const clumped = rng.unit() < s.clump;
        const pick = rng.unit();
        const angle = rng.range(.{ 0, std.math.tau });
        const spot = uniformIn(c, fan[0 .. c.len - 2], rng.unit(), rng.unit(), rng.unit());
        const placed = out.items[first..];
        const fit: ?struct { Vec3, f32 } = for ([_]f32{ drawn, @max(s.min_reach, drawn * s.size_step) }) |reach| {
            const p = if (clumped and placed.len > 0) beside: {
                const o = placed[@min(placed.len - 1, @as(usize, @intFromFloat(pick * @as(f32, @floatFromInt(placed.len)))))];
                const dir = e1.scale(@cos(angle)).add(e2.scale(@sin(angle)));
                break :beside o.center.add(dir.scale(o.reach + reach + @max(o.margin, margin) + clump_slack));
            } else spot;
            if (insideBy(c, &inward, p, reach) and clearOf(placed, p, reach, margin)) break .{ p, reach };
        } else null;
        const p, const reach = fit orelse {
            fails += 1;
            continue;
        };
        const flat = shape(s, &rng) orelse {
            fails += 1;
            continue;
        };
        fails = 0;
        var outline: [6]Vec3 = undefined;
        for (&outline, flat) |*o, f| o.* = e1.scale(f[0] * reach).add(e2.scale(f[1] * reach));
        covered += flatArea(flat) * reach * reach;
        try out.append(gpa, .{
            .cell = cell,
            .part = index,
            .center = p,
            .up = up,
            .outline = outline,
            .reach = reach,
            .margin = margin,
            .height = reach * rng.range(s.height),
            .inset = rng.range(s.inset),
            .shade = rng.range(s.shade),
        });
    }
}

/// A point uniform over convex polygon `c`, from three uniform draws: the
/// first picks a tri of its fan by `fan` (each tri's running area), the
/// other two a point in it.
fn uniformIn(c: []const Vec3, fan: []const f32, pick: f32, du: f32, dv: f32) Vec3 {
    const at = pick * fan[fan.len - 1];
    const i = for (fan, 0..) |f, i| {
        if (at < f) break i;
    } else fan.len - 1;
    // Fold the unit square's far half back into the tri.
    const u, const v = if (du + dv > 1) .{ 1 - du, 1 - dv } else .{ du, dv };
    return c[0].add(c[i + 1].sub(c[0]).scale(u)).add(c[i + 2].sub(c[0]).scale(v));
}

/// Whether `p`, in a polygon's plane, lies at least `d` inside every edge.
/// @param inward {[]const Vec3} each edge's unit normal into the polygon.
fn insideBy(c: []const Vec3, inward: []const Vec3, p: Vec3, d: f32) bool {
    for (c, inward[0..c.len]) |a, n| {
        if (p.sub(a).dot(n) < d) return false;
    }
    return true;
}

/// Whether a stone at `p` of `reach` and `margin` keeps clear of `placed`.
fn clearOf(placed: []const Stone, p: Vec3, reach: f32, margin: f32) bool {
    for (placed) |o| {
        if (p.sub(o.center).length() < reach + o.reach + @max(margin, o.margin)) return false;
    }
    return true;
}

/// The area of an outline in the plane.
fn flatArea(o: [6][2]f32) f32 {
    var sum: f32 = 0;
    for (0..6) |i| {
        const a = o[i];
        const b = o[(i + 1) % 6];
        sum += a[0] * b[1] - b[0] * a[1];
    }
    return sum / 2;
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

/// The random factor of one part: a SplitMix64 stream seeded from the
/// settings' seed and the part's cell and index alone.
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

/// Stone `st`'s part, in `chunk`.
fn partOf(chunk: Chunk, st: Stone) !Part {
    for (chunk.cells, 0..) |c, i| {
        if (c.hex().eql(st.cell)) return .of(chunk.cellTris(i), st.part);
    }
    return error.NoSuchCell;
}

fn triArea(t: Chunk.Tri) f32 {
    return t.b.sub(t.a).cross(t.c.sub(t.a)).length() / 2;
}

fn median(gpa: std.mem.Allocator, values: []const f32) !f32 {
    const sorted = try gpa.dupe(f32, values);
    defer gpa.free(sorted);
    std.mem.sort(f32, sorted, {}, std.sort.asc(f32));
    return sorted[sorted.len / 2];
}

test "parts: flat convex polygons, counter-clockwise, that tile a cell's tris" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    for (0..chunk.cells.len) |i| {
        const tris = chunk.cellTris(i);
        var tri_area: f32 = 0;
        for (tris) |t| tri_area += triArea(t);
        var part_area: f32 = 0;
        for (0..parts_per_cell) |k| {
            const p: Part = .of(tris, @intCast(k));
            try testing.expectEqual(@as(u8, switch (Part.kind(@intCast(k))) {
                .top => 6,
                .quad => 4,
                .junction => 3,
            }), p.n);
            const av = p.areaVector();
            try testing.expect(av.y > 0);
            part_area += av.length() / 2;
            const n = av.normalize();
            const c = p.slice();
            for (c, 0..) |a, j| {
                try testing.expectApproxEqAbs(0, a.sub(c[0]).dot(n), 1e-3);
                const b = c[(j + 1) % c.len];
                const d = c[(j + 2) % c.len];
                try testing.expect(b.sub(a).cross(d.sub(b)).dot(n) > 0);
            }
        }
        try testing.expectApproxEqRel(tri_area, part_area, 1e-4);
    }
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

test "every stone lies inside its part, on it, and clear of the others" {
    var stones = try fixtureStones(NoEdits{});
    defer stones.deinit(testing.allocator);
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const s: Settings = .{};
    try testing.expect(stones.items.len > 500);
    for (stones.items, 0..) |st, i| {
        const part = try partOf(chunk, st);
        const n = part.areaVector().normalize();
        const c = part.slice();
        for (c, 0..) |a, k| {
            const inward = n.cross(c[(k + 1) % c.len].sub(a)).normalize();
            try testing.expect(st.center.sub(a).dot(inward) >= st.reach * 0.999);
        }
        // On the part's plane, its axis the part's normal.
        try testing.expectApproxEqAbs(0, st.center.sub(c[0]).dot(n), 1e-3);
        try testing.expectApproxEqAbs(1, st.up.dot(n), 1e-5);
        try testing.expect(st.reach >= s.min_reach and st.reach <= s.max_reach);
        try testing.expect(st.margin >= 0 and st.margin <= s.max_margin);
        var far: f32 = 0;
        for (st.outline, 0..) |o, k| {
            far = @max(far, o.length());
            try testing.expectApproxEqAbs(0, o.dot(st.up), 1e-4); // in the plane
            // Counter-clockwise round `up`.
            try testing.expect(o.cross(st.outline[(k + 1) % 6]).dot(st.up) > 0);
        }
        try testing.expectApproxEqAbs(st.reach, far, 1e-4);
        for (stones.items[i + 1 ..]) |o| {
            if (o.cell.eql(st.cell) and o.part == st.part) {
                try testing.expect(st.center.sub(o.center).length() >= st.reach + o.reach + @max(st.margin, o.margin) - 1e-4);
            }
        }
    }
}

test "size and density don't depend on the part's kind" {
    var stones = try fixtureStones(NoEdits{});
    defer stones.deinit(testing.allocator);
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const s: Settings = .{};
    // Every part here fits the largest stone, so sizes compare as drawn.
    var reaches: [3]std.ArrayListUnmanaged(f32) = @splat(.empty);
    defer for (&reaches) |*r| r.deinit(testing.allocator);
    // Stones and area of the parts with at least half the most cover.
    var count: [3]f32 = @splat(0);
    var area: [3]f32 = @splat(0);
    for (0..chunk.cells.len) |i| for (0..parts_per_cell) |k| {
        const p: Part = .of(chunk.cellTris(i), @intCast(k));
        if (cover(s, p) >= s.max_cover / 2) area[@backingInt(Part.kind(@intCast(k)))] += p.areaVector().length() / 2;
    };
    for (stones.items) |st| {
        const kind = @backingInt(Part.kind(st.part));
        try reaches[kind].append(testing.allocator, st.reach);
        if (cover(s, try partOf(chunk, st)) >= s.max_cover / 2) count[kind] += 1;
    }
    var all: std.ArrayListUnmanaged(f32) = .empty;
    defer all.deinit(testing.allocator);
    for (reaches) |r| try all.appendSlice(testing.allocator, r.items);
    const mid = try median(testing.allocator, all.items);
    const density = (count[0] + count[1] + count[2]) / (area[0] + area[1] + area[2]);
    for (reaches, count, area) |r, n, a| {
        try testing.expect(r.items.len > 50);
        try testing.expectApproxEqRel(mid, try median(testing.allocator, r.items), 0.15);
        try testing.expect(a > 20);
        try testing.expectApproxEqRel(density, n / a, 0.2);
    }
}

test "spacing varies: some stones nearly touch, others stand apart" {
    var stones = try fixtureStones(NoEdits{});
    defer stones.deinit(testing.allocator);
    const s: Settings = .{};
    // Each stone's clear ground to its nearest neighbour in its part.
    var gaps: std.ArrayListUnmanaged(f32) = .empty;
    defer gaps.deinit(testing.allocator);
    for (stones.items, 0..) |a, i| {
        var nearest: ?f32 = null;
        for (stones.items, 0..) |b, j| {
            if (i == j or !a.cell.eql(b.cell) or a.part != b.part) continue;
            const gap = a.center.sub(b.center).length() - a.reach - b.reach;
            nearest = @min(nearest orelse gap, gap);
        }
        if (nearest) |g| try gaps.append(testing.allocator, g);
    }
    try testing.expect(gaps.items.len > 300);
    var mean: f32 = 0;
    var least: f32 = std.math.inf(f32);
    for (gaps.items) |g| {
        mean += g;
        least = @min(least, g);
    }
    mean /= @floatFromInt(gaps.items.len);
    var variance: f32 = 0;
    for (gaps.items) |g| variance += (g - mean) * (g - mean);
    variance /= @floatFromInt(gaps.items.len);
    try testing.expect(@sqrt(variance) / mean > 0.8);
    try testing.expect(least < 0.02);
    try testing.expect(mean > s.max_margin);
}

test "stones cluster: many parts have none, some hold several, of every kind" {
    var stones = try fixtureStones(NoEdits{});
    defer stones.deinit(testing.allocator);
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var per_part = std.AutoHashMap(struct { Hex, u8 }, u32).init(testing.allocator);
    defer per_part.deinit();
    var kinds: [3]usize = @splat(0);
    for (stones.items) |st| {
        const gop = try per_part.getOrPut(.{ st.cell, st.part });
        gop.value_ptr.* = if (gop.found_existing) gop.value_ptr.* + 1 else 1;
        kinds[@backingInt(Part.kind(st.part))] += 1;
    }
    const parts: f32 = @floatFromInt(chunk.cells.len * parts_per_cell);
    const covered = @as(f32, @floatFromInt(per_part.count())) / parts;
    try testing.expect(covered > 0.05 and covered < 0.6);
    var most: u32 = 0;
    var it = per_part.valueIterator();
    while (it.next()) |n| most = @max(most, n.*);
    try testing.expect(most >= 5);
    for (kinds) |n| try testing.expect(n > 0);
}

test "the same chunk gives the same stones" {
    var a = try fixtureStones(NoEdits{});
    defer a.deinit(testing.allocator);
    var b = try fixtureStones(NoEdits{});
    defer b.deinit(testing.allocator);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a.items), std.mem.sliceAsBytes(b.items));
}

test "a dig clears just the stones a build with its edit leaves out" {
    var all = try fixtureStones(NoEdits{});
    defer all.deinit(testing.allocator);
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain: Terrain = .init(testing.allocator, world.chunk_radius, world.hex_size);
    defer terrain.deinit();
    try terrain.insert(chunk);
    // A cell with stones round it, and one at the chunk's centre.
    for ([_]Hex{ all.items[all.items.len / 2].cell, chunk.coord.toHigherRes(world.chunk_radius) }) |dug| {
        var some = try fixtureStones(OneCell{ .cell = dug });
        defer some.deinit(testing.allocator);
        var kept: usize = 0;
        for (all.items) |st| {
            const in_some = for (some.items) |o| {
                if (std.meta.eql(o, st)) break true;
            } else false;
            try testing.expectEqual(!in_some, clearedBy(.{}, &terrain, dug, st));
            if (in_some) kept += 1;
        }
        // Nothing else changed.
        try testing.expectEqual(some.items.len, kept);
        try testing.expect(some.items.len <= all.items.len);
        for (some.items) |st| try testing.expect(!st.cell.eql(dug));
    }
    try testing.expect(clearedBy(.{}, &terrain, all.items[all.items.len / 2].cell, all.items[all.items.len / 2]));
}

test "every part touches its own cell, and only it or its neighbours" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const s: Settings = .{};
    for (chunk.cells, 0..) |cell, i| {
        for (0..parts_per_cell) |k| {
            const part: Part = .of(chunk.cellTris(i), @intCast(k));
            var own = false;
            for (part.slice()) |v| {
                const h = Hex.fromWorld(v.x, v.z, s.hex_size);
                own = own or h.eql(cell.hex());
                try testing.expect(h.distance(cell.hex()) <= 1);
            }
            try testing.expect(own);
            // A top touches its cell alone.
            if (k == 0) try testing.expect(!touchesEdit(s, part, struct {
                c: Hex,
                pub fn edited(e: @This(), h: Hex) bool {
                    return !h.eql(e.c);
                }
            }{ .c = cell.hex() }));
        }
    }
}
