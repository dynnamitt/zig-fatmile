//! Where stones lie: in clusters over a chunk's terrain, part by part.
//!
//! A cell's `tri_sequence` makes `Part.per_cell` parts (`Part`), each a flat
//! convex polygon: its hex top, its 3 gap quads and its 2 junction tris.
//! Placement depends on a part's area and outline alone, never on how many
//! tris it is cut into.
//!
//! A third noise (`Settings.seed`, the game's own `Fbm`; the terrain's two
//! are apicult's), sampled at a part's centroid, sets how much of the part
//! its stones' bases cover: none below the first of `Pool.levels`,
//! rising to `max_cover` at the second. Stones are added until they cover
//! that much, or until `attempts` tries in a row fail, so the stones per m²
//! follow one rule everywhere: a big hex top gets more stones, not bigger
//! ones. Each stone's reach is drawn from one mix between `min_reach` and
//! `max_reach`, leaning to small stones (`small_bias`); one that doesn't fit
//! is tried once more a `size_step` smaller, so small parts get small stones
//! because only those fit. A stone's centre lies at least `inside` × its
//! reach from every edge of its part, so it may hang over onto the next part
//! whatever that one's slope (`hangsOver`; its whole base still counts
//! towards its own part's cover), and it keeps clear of the part's other
//! stones by both reaches plus the larger of the two stones' own `margin`s,
//! drawn up to `max_margin`. With odds `clump` a new stone is drawn just
//! clear of one already in its part, otherwise anywhere in it: tight groups
//! with open ground between them.
//!
//! Which mineral a stone is comes from a stream of its own (`Pool.minerals`),
//! so the mix changes no stone's place, size or shape.
//!
//! A biome changes the cover, how far the noise's clusters spread, and the
//! minerals' shares (`Traits.Stones`), by the biome of the part, which is also
//! the one that colours it.
//!
//! Every random draw is seeded from `Settings.seed` and the part (its cell
//! and its index), so a chunk built again gives the same stones. Parts
//! steeper than `max_slope` get none, nor do parts touching a cell with a
//! stored edit, and `dropNearEdits` drops stones hanging over ground an edit
//! may have lowered (`clears`): digging clears the stones round a cell for
//! good, with nothing stored but the edit (`clearedBy` names the ones a dig
//! clears). `shrooms` also drops a stone hanging over an infant of the next
//! part.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const Params = @import("Params.zig");
const Part = @import("Part.zig");
const PropMesh = @import("PropMesh.zig");
const Fbm = @import("Fbm.zig");
const Rng = @import("geom").Rng;
const rock = @import("rock");
const outline = @import("geom").outline;
const scatter = @import("scatter.zig");
const Hex = @import("Hex.zig");
const Stone = @import("Stone.zig");
const Terrain = @import("Terrain.zig");
const Traits = @import("Traits.zig");
const Vec3 = @import("geom").Vec3;
const world = @import("world.zig");

/// The world's own numbers, before a biome changes them (`Traits.Stones`).
pub const Pool = struct {
    /// Most of a part's area its stones' bases cover.
    max_cover: f32 = 0.045,
    /// Noise levels, mapped to `0..1`: no stones below the first,
    /// `max_cover` from the second. Fbm seldom strays far from the middle,
    /// so they sit near it.
    levels: [2]f32 = .{ 0.52, 0.72 },
    /// Size of the clusters: the noise's scale, in metres.
    scale: f32 = 16,
    /// Smallest stones.
    min_reach: f32 = 0.12,
    /// No huge rocks.
    max_reach: f32 = 0.6,
    /// How far the size mix leans to small stones: a reach is
    /// `min_reach · (max_reach / min_reach)^(u^small_bias)`, `u` uniform in `0..1`.
    small_bias: f32 = 1.5,
    /// A stone that doesn't fit is tried once more at this fraction of its reach.
    size_step: f32 = 0.6,
    /// Most clear ground a stone keeps round it, in metres; each draws its own.
    max_margin: f32 = 0.15,
    /// Odds that a new stone is drawn just clear of one already in its part.
    clump: f32 = 0.6,
    /// Steepest part that gets stones, in degrees from level.
    max_slope: f32 = 45,
    /// How far inside every edge of its part a stone's centre lies, as a
    /// fraction of its reach: 1 keeps it wholly on the part; less lets it
    /// hang over onto the next, for looser, less tidy clusters.
    inside: f32 = 0.5,
    /// Failed tries in a row before a part takes no more stones.
    attempts: u32 = 12,
    /// Stones of less reach than this are decor: drawn, but no entity.
    decor_reach: f32 = 0.25,
    /// How many stones are of each mineral, against the others' numbers.
    minerals: Shares = .{ .basalt = 11, .quartz = 3, .malachite = 2, .rhodonite = 2, .sulphur = 2 },

    pub const Shares = std.enums.EnumFieldStruct(rock.minerals.Kind, f32, null);
    pub const ranges = .{
        .max_cover = [2]f32{ 0, 0.3 },
        .levels = [2]f32{ 0, 1 },
        .scale = [2]f32{ 2, 200 },
        .min_reach = [2]f32{ 0.05, 0.5 },
        .max_reach = [2]f32{ 0.05, PropMesh.max_size },
        .small_bias = [2]f32{ 0.2, 5 },
        .size_step = [2]f32{ 0.1, 1 },
        .max_margin = [2]f32{ 0, 1 },
        .clump = [2]f32{ 0, 1 },
        .max_slope = [2]f32{ 0, 80 },
        .inside = [2]f32{ 0, 1 },
        .attempts = [2]f32{ 1, 40 },
        .decor_reach = [2]f32{ 0, 0.6 },
        .minerals = [2]f32{ 0, 100 },
    };
    pub const brief = "Where stones lie: how much ground they cover inside a cluster, the noise levels clusters lie between, sizes in m, shares of the minerals, the reach under which a stone is decor";
};

/// What placement goes by; the defaults are the pool's alone, no biome changing them.
pub const Settings = struct {
    /// Seeds the noise that says how much of a part its stones cover, by its
    /// centroid, and every random draw.
    seed: u32 = world.stone_seed,
    /// Hex size of the terrain (centre to corner), to find the cells a part touches.
    hex_size: f32 = world.hex_size,
    pool: Pool = .{},
    /// What each biome changes; a stone goes by that of its part.
    land: Traits.Map = .{},

    pub fn of(seeds: world.Seeds, params: *const Params) Settings {
        return .{ .seed = seeds.stone, .pool = params.stones, .land = .of(seeds, params.biomes) };
    }

    fn noise(s: *const Settings) Fbm {
        return .{ .seed = s.seed, .scale = s.pool.scale };
    }
};

/// Slack on a clumped stone's distance, in metres, so rounding never makes
/// it touch the stone it was drawn beside.
const clump_slack: f32 = 1e-3;
/// A part's index plus this is its stones' stream of minerals, past those of the parts.
const mineral_stream = Part.per_cell;
/// Every part touching a cell lies within this many hex sizes of the cell's
/// centre, seen from above: its corners lie on the tops of the cell and its
/// neighbours, short of their centres.
const touch_radius: f32 = @sqrt(3.0);
/// Hex distance from a stone's cell that holds every cell `clears` can name.
const near_cells = 2;

/// Appends chunk `chunk`'s stones to `out`, cell by cell and part by part.
/// @param edited {anytype} has `fn edited(Hex) bool`: whether a cell has a
///   stored edit (`Edits`). Parts touching one get no stones
///   (`Part.touchesEdit`).
pub fn forChunk(s: Settings, chunk: Chunk, edited: anytype, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Stone)) error{OutOfMemory}!void {
    for (chunk.cells, 0..) |cell, i| {
        const tris = chunk.cellTris(i);
        for (0..Part.per_cell) |k| {
            const part: Part = .of(tris, @intCast(k));
            if (part.touchesEdit(s.hex_size, edited)) continue;
            try forPart(s, part, cell.hex(), @intCast(k), gpa, out);
        }
    }
}

/// Removes from `list` the stones of `chunk`'s own cells that hang over
/// their part near a cell `edited` names (`clears`). `props.forChunk`
/// calls it after the shrooms placed their infants against the stones as
/// placed, so a dig never frees room for a new one.
/// @param edited {anytype} has `fn edited(Hex) bool` (`Edits`).
pub fn dropNearEdits(hex_size: f32, chunk: Chunk, edited: anytype, list: *std.ArrayListUnmanaged(Stone)) void {
    var kept: usize = 0;
    for (list.items) |st| {
        const part: Part = .ofCell(chunk, st.cell, st.part);
        if (hangsOver(part, st) and nearEdit(hex_size, st, edited)) continue;
        list.items[kept] = st;
        kept += 1;
    }
    list.shrinkRetainingCapacity(kept);
}

/// Whether `stone` hangs over the edge of `part`, its own: its centre lies
/// less than its reach inside an edge.
pub fn hangsOver(part: Part, stone: Stone) bool {
    return !part.insideBy(&part.inward(stone.form.up), stone.center, stone.form.reach);
}

/// Whether a dig of `cell` clears `stone`, which lies on `part`: when its
/// part touches `cell`, or it hangs over its part within its reach of one
/// that may (within `touch_radius` of `cell`'s centre). The rule `forChunk`
/// and `dropNearEdits` leave stones out by, so a dug chunk keeps just the
/// stones a fresh build would place.
pub fn clears(hex_size: f32, part: Part, stone: Stone, cell: Hex) bool {
    return part.touchesCell(hex_size, cell) or
        (hangsOver(part, stone) and nearCell(hex_size, stone, cell));
}

/// `clears`, for a stone of a loaded cell.
/// @param terrain {*const Terrain} holds the stone's cell; a stone of a cell
///   that isn't loaded is kept.
pub fn clearedBy(terrain: *const Terrain, cell: Hex, stone: Stone) bool {
    const part = terrain.part(stone.cell, stone.part) orelse return false;
    return clears(terrain.hex_size, part, stone, cell);
}

/// Whether `stone` reaches within `touch_radius` of `cell`'s centre, seen from above.
fn nearCell(hex_size: f32, stone: Stone, cell: Hex) bool {
    const c = cell.toWorld(hex_size);
    const dx = stone.center.x - c[0];
    const dz = stone.center.z - c[1];
    const r = stone.form.reach + touch_radius * hex_size;
    return dx * dx + dz * dz < r * r;
}

/// Whether `stone` is `nearCell` any cell `edited` names.
fn nearEdit(hex_size: f32, stone: Stone, edited: anytype) bool {
    var buf: [Hex.rangeCount(near_cells)]Hex = undefined;
    for (Hex.fromWorld(stone.center.x, stone.center.z, hex_size).spiral(near_cells, &buf)) |h| {
        if (edited.edited(h) and nearCell(hex_size, stone, h)) return true;
    }
    return false;
}

comptime {
    // A cell `near_cells + 1` away lies at least 1.5·(near_cells + 1) hex
    // sizes from the stone's cell's centre: past the stone's own hexagon (1)
    // and `nearCell`'s reach.
    std.debug.assert(1 + Pool.ranges.max_reach[1] * Traits.Stones.ranges.size[1] / world.hex_size + touch_radius < 1.5 * (near_cells + 1));
}

/// How much of `part` its stones' bases cover, by the noise at its centroid.
/// @param traits {Traits.Stones} its biome's.
/// @returns {f32} in `0..max_cover · amount`.
pub fn cover(s: Settings, part: Part, traits: Traits.Stones) f32 {
    const mid = part.centroid();
    return s.noise().level(Traits.widened(s.pool.levels, traits.spread), mid.x, mid.z) * s.pool.max_cover * traits.amount;
}

/// How many stones are of each mineral in a biome with `traits`.
fn shares(s: Settings, traits: Traits.Stones) std.EnumArray(rock.minerals.Kind, f32) {
    var out: std.EnumArray(rock.minerals.Kind, f32) = .init(s.pool.minerals);
    inline for (comptime std.enums.values(rock.minerals.Kind)) |kind| out.getPtr(kind).* *= @field(traits.minerals, @tagName(kind));
    return out;
}

/// Appends the stones of one part to `out`.
/// @param cell {Hex} the cell owning the part.
/// @param index {u8} its index in the cell (`Part.of`).
pub fn forPart(s: Settings, part: Part, cell: Hex, index: u8, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Stone)) error{OutOfMemory}!void {
    const area = part.fan()[part.n - 3];
    if (!(area > 0)) return;
    const up = part.normal();
    if (up.y < @cos(std.math.degreesToRadians(s.pool.max_slope))) return;
    // No circle wider than `2·area / perimeter` fits in a convex polygon.
    if (2 * area / part.perimeter() < s.pool.inside * s.pool.min_reach) return;
    const traits = s.land.ofPart(cell, index).stones;
    const target = cover(s, part, traits) * area;
    if (!(target > 0)) return;
    var rng = Rng.init(s.seed, cell.key(), index);
    var placer: Placer = .{ .pool = &s.pool, .shares = shares(s, traits), .size = traits.size, .minerals = .init(s.seed, cell.key(), mineral_stream + index), .cell = cell, .index = index, .gpa = gpa, .out = out, .first = out.items.len };
    try scatter.fill(&part, up, &rng, target, s.pool.attempts, s.pool.clump, &placer);
}

/// Places one part's stones for `scatter.fill`.
const Placer = struct {
    pool: *const Pool,
    /// How many are of each mineral here.
    shares: std.EnumArray(rock.minerals.Kind, f32),
    /// Times each reach drawn (`Traits.Stones.size`).
    size: f32,
    /// Draws each stone's mineral.
    minerals: Rng,
    cell: Hex,
    index: u8,
    gpa: std.mem.Allocator,
    out: *std.ArrayListUnmanaged(Stone),
    /// The part's first stone in `out`.
    first: usize,

    const Drawn = struct { reach: f32, margin: f32 };

    pub fn count(p: *const Placer) usize {
        return p.out.items.len - p.first;
    }

    pub fn draw(p: *const Placer, rng: *Rng) Drawn {
        const s = p.pool;
        const reach = p.size * s.min_reach * @exp(@log(s.max_reach / s.min_reach) * std.math.pow(f32, rng.unit(), s.small_bias));
        return .{ .reach = reach, .margin = rng.range(.{ 0, s.max_margin }) };
    }

    pub fn place(p: *Placer, rng: *Rng, d: Drawn, spot: scatter.Spot, plane: *const scatter.Plane) error{OutOfMemory}!?f32 {
        const s = p.pool;
        const placed = p.out.items[p.first..];
        // As drawn, or once more a step smaller.
        const reach, const at = for ([_]f32{ d.reach, @max(s.min_reach * p.size, d.reach * s.size_step) }) |reach| {
            const at = switch (spot) {
                .beside => |b| beside: {
                    const o = placed[b.index];
                    break :beside o.center.add(b.dir.scale(o.form.reach + reach + @max(o.margin, d.margin) + clump_slack));
                },
                .at => |at| at,
            };
            if (plane.part.insideBy(&plane.edges, at, s.inside * reach) and clearOf(placed, at, reach, d.margin)) break .{ reach, at };
        } else return null;
        const mineral = if (Rng.weighted(&p.shares.values, p.minerals.unit())) |i| std.enums.values(rock.minerals.Kind)[i] else .basalt;
        const base = rock.Form.drawBase(mineral, rng) orelse return null;
        try p.out.append(p.gpa, .{
            .form = .init(mineral, base, reach, .{ .e1 = plane.e1, .e2 = plane.e2, .up = plane.up }, rng),
            .cell = p.cell,
            .part = p.index,
            .center = at,
            .margin = d.margin,
        });
        return outline.area(base) * reach * reach;
    }
};

/// Whether a stone at `p` of `reach` and `margin` keeps clear of `placed`.
fn clearOf(placed: []const Stone, p: Vec3, reach: f32, margin: f32) bool {
    for (placed) |o| {
        if (p.sub(o.center).length() < reach + o.form.reach + @max(margin, o.margin)) return false;
    }
    return true;
}

const testing = std.testing;
const test_data = @import("test_data.zig");

const NoEdits = test_data.NoEdits;
const OneCell = test_data.OneCell;

fn fixtureStones(edited: anytype) !std.ArrayListUnmanaged(Stone) {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var out: std.ArrayListUnmanaged(Stone) = .empty;
    errdefer out.deinit(testing.allocator);
    try forChunk(.{}, chunk, edited, testing.allocator, &out);
    dropNearEdits(world.hex_size, chunk, edited, &out);
    return out;
}

/// Stone `st`'s part, in `chunk`.
fn median(gpa: std.mem.Allocator, values: []const f32) !f32 {
    const sorted = try gpa.dupe(f32, values);
    defer gpa.free(sorted);
    std.mem.sort(f32, sorted, {}, std.sort.asc(f32));
    return sorted[sorted.len / 2];
}

test "every stone's centre lies `inside` its part, on it, and clear of the others" {
    var stones = try fixtureStones(NoEdits{});
    defer stones.deinit(testing.allocator);
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const s: Settings = .{};
    try testing.expect(stones.items.len > 500);
    for (stones.items, 0..) |st, i| {
        const part: Part = .ofCell(chunk, st.cell, st.part);
        const n = part.normal();
        const c = part.slice();
        try testing.expect(part.insideBy(&part.inward(n), st.center, s.pool.inside * st.form.reach * 0.999));
        // On the part's plane, its axis the part's normal.
        try testing.expectApproxEqAbs(0, st.center.sub(c[0]).dot(n), 1e-3);
        try testing.expectApproxEqAbs(1, st.form.up.dot(n), 1e-5);
        try testing.expect(st.form.reach >= s.pool.min_reach and st.form.reach <= s.pool.max_reach);
        try testing.expect(st.margin >= 0 and st.margin <= s.pool.max_margin);
        var far: f32 = 0;
        for (st.form.outline, 0..) |o, k| {
            far = @max(far, o.length());
            try testing.expectApproxEqAbs(0, o.dot(st.form.up), 1e-4); // in the plane
            // Counter-clockwise round `up`.
            try testing.expect(o.cross(st.form.outline[(k + 1) % 6]).dot(st.form.up) > 0);
        }
        try testing.expectApproxEqAbs(st.form.reach, far, 1e-4);
        for (stones.items[i + 1 ..]) |o| {
            if (o.cell.eql(st.cell) and o.part == st.part) {
                try testing.expect(st.center.sub(o.center).length() >= st.form.reach + o.form.reach + @max(st.margin, o.margin) - 1e-4);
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
    for (0..chunk.cells.len) |i| for (0..Part.per_cell) |k| {
        const p: Part = .of(chunk.cellTris(i), @intCast(k));
        if (cover(s, p, .{}) >= s.pool.max_cover / 2) area[@backingInt(Part.kind(@intCast(k)))] += p.area();
    };
    for (stones.items) |st| {
        const kind = @backingInt(Part.kind(st.part));
        try reaches[kind].append(testing.allocator, st.form.reach);
        if (cover(s, .ofCell(chunk, st.cell, st.part), .{}) >= s.pool.max_cover / 2) count[kind] += 1;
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
            const gap = a.center.sub(b.center).length() - a.form.reach - b.form.reach;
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
    try testing.expect(mean > s.pool.max_margin);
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
    const parts: f32 = @floatFromInt(chunk.cells.len * Part.per_cell);
    const covered = @as(f32, @floatFromInt(per_part.count())) / parts;
    try testing.expect(covered > 0.05 and covered < 0.6);
    var most: u32 = 0;
    var it = per_part.valueIterator();
    while (it.next()) |n| most = @max(most, n.*);
    try testing.expect(most >= 5);
    for (kinds) |n| try testing.expect(n > 0);
}

test "minerals come in their shares, and change no stone but its colour" {
    var mixed = try fixtureStones(NoEdits{});
    defer mixed.deinit(testing.allocator);
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var plain: std.ArrayListUnmanaged(Stone) = .empty;
    defer plain.deinit(testing.allocator);
    var only: Settings = .{};
    only.pool.minerals = .{ .basalt = 1, .quartz = 0, .malachite = 0, .rhodonite = 0, .sulphur = 0 };
    try forChunk(only, chunk, NoEdits{}, testing.allocator, &plain);
    try testing.expectEqual(plain.items.len, mixed.items.len);
    var counts: std.EnumArray(rock.minerals.Kind, f32) = .initFill(0);
    for (mixed.items, plain.items) |m, p| {
        counts.getPtr(m.form.mineral).* += 1;
        var same = m;
        same.form.mineral = .basalt;
        try testing.expectEqual(p, same);
    }
    const weights = shares(.{}, .{});
    var sum: f32 = 0;
    for (weights.values) |w| sum += w;
    const n: f32 = @floatFromInt(mixed.items.len);
    for (weights.values, counts.values) |w, c| try testing.expectApproxEqAbs(w / sum, c / n, 0.05);
}

test "the same chunk gives the same stones" {
    var a = try fixtureStones(NoEdits{});
    defer a.deinit(testing.allocator);
    var b = try fixtureStones(NoEdits{});
    defer b.deinit(testing.allocator);
    try testing.expectEqualSlices(Stone, a.items, b.items);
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
            try testing.expectEqual(!in_some, clearedBy(&terrain, dug, st));
            if (in_some) kept += 1;
        }
        // Nothing else changed.
        try testing.expectEqual(some.items.len, kept);
        try testing.expect(some.items.len <= all.items.len);
        for (some.items) |st| try testing.expect(!st.cell.eql(dug));
    }
    try testing.expect(clearedBy(&terrain, all.items[all.items.len / 2].cell, all.items[all.items.len / 2]));
}

test "every part lies within touch_radius of each cell it touches" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const s: Settings = .{};
    var worst: f32 = 0;
    for (0..chunk.cells.len) |i| for (0..Part.per_cell) |k| {
        const part: Part = .of(chunk.cellTris(i), @intCast(k));
        for (part.slice()) |touched| {
            const c = Hex.fromWorld(touched.x, touched.z, s.hex_size).toWorld(s.hex_size);
            for (part.slice()) |v| worst = @max(worst, std.math.hypot(v.x - c[0], v.z - c[1]) / s.hex_size);
        }
    };
    try testing.expect(worst < touch_radius);
}

test "every part touches its own cell, and only it or its neighbours" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const s: Settings = .{};
    for (chunk.cells, 0..) |cell, i| {
        for (0..Part.per_cell) |k| {
            const part: Part = .of(chunk.cellTris(i), @intCast(k));
            var own = false;
            for (part.slice()) |v| {
                const h = Hex.fromWorld(v.x, v.z, s.hex_size);
                own = own or h.eql(cell.hex());
                try testing.expect(h.distance(cell.hex()) <= 1);
            }
            try testing.expect(own);
            // A top touches its cell alone.
            if (k == 0) try testing.expect(!part.touchesEdit(s.hex_size, struct {
                c: Hex,
                pub fn edited(e: @This(), h: Hex) bool {
                    return !h.eql(e.c);
                }
            }{ .c = cell.hex() }));
        }
    }
}
