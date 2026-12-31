//! Where shrooms grow: in patches over a chunk's terrain, after its stones.
//!
//! The game's own noise (`Settings.noise`, an `Fbm` like the stones', with
//! its own seed) gives a `level` in `0..1` everywhere: 0 outside a patch,
//! rising to 1 inside. Youth, adults and ancients grow only in patches, and
//! the infants round them.
//!
//! **Youth, adults and ancients** (`placeObstacles`): each cell rolls once per age, at
//! `ShroomPool.odds` × the level at its centre, and takes the oldest age
//! it rolled that fits, at most one per cell. A shroom stands on one of its
//! cell's parts (`Part`: the hex top, a gap quad or a junction) no steeper
//! than its age's `max_slope`, its stem at least `stem_margin` inside the
//! part's edges seen from above. Every cell whose hexagon its cap reaches
//! must be an own cell of the chunk, and the cap's underside must clear the
//! highest of their heights by the age's `clearance` (a gap between two
//! cells never rises above the higher, so this bounds the ground under the
//! cap). A cap too low is raised, up to its age's `raise_to`, if that's
//! enough: an ancient on a hillside stands taller.
//! Two obstacles keep their caps `cap_margin` apart, unless the younger
//! one stands wholly under the older's cap; the older wins, then the one
//! met first.
//!
//! **Infants** (`strays`) stray round every youth, adult and ancient: each
//! draws `0..ShroomPool.Infants.ring_max` of them, whatever its size, at
//! random angles, `ring_scatter` at most past its stem (and their own margin).
//! One stands wholly inside a part no steeper than `max_slope`, clear of the
//! part's stones and infants, of every obstacle (its stem, and its cap unless
//! it fits under it) and of the trunks; a spot that fails is tried once
//! smaller, then given up. Stones under an obstacle's stem or cap go, and so
//! do stones hanging over (`stones.hangsOver`) onto an infant of another part:
//! an infant never depends on another part's stones, so a dig, which clears
//! such a stone (`stones.clears`), can't add one.
//!
//! A biome changes each obstacle age's odds and how far its patches spread,
//! and how many infants stray round one and how far (`Traits`, of the
//! obstacle's cell), whatever the species.
//!
//! Trees (`trees`) stand first: no shroom meets a trunk, and an obstacle's cap
//! keeps under what hangs over it. (Infants are lower than any branch.)
//!
//! **Digs only take shrooms away.** Obstacles are placed on the ground as
//! generated: every part a dug cell touches is put back at the cell's
//! `Edits.original` height first. So a dig never moves or adds one, and
//! infants and stones are checked against the same set, and an obstacle dug
//! away keeps its infants. Then, as for stones, a shroom whose part touches a
//! dug cell is dropped, and `clearedBy` names the ones a new dig clears. Each
//! infant draws from a stream of its own and keeps clear of its own part's
//! alone, so one dropped moves no other. Every draw is seeded by
//! `Settings.noise.seed` and a cell, so a chunk built again gives the same shrooms.
const std = @import("std");
const CellParts = @import("CellParts.zig");
const Chunk = @import("Chunk.zig");
const Fbm = @import("Fbm.zig");
const Hex = @import("Hex.zig");
const Params = @import("Params.zig");
const Part = @import("Part.zig");
const Rng = @import("geom").Rng;
const Shroom = @import("Shroom.zig");
const ShroomPool = @import("ShroomPool.zig");
const Stone = @import("Stone.zig");
const Terrain = @import("Terrain.zig");
const Traits = @import("Traits.zig");
const Vec3 = @import("geom").Vec3;
const Grove = @import("trees.zig").Grove;
const world = @import("world.zig");
const Form = @import("shroom").Form;
const Species = @import("shroom").Species;
const Age = Species.Age;
const Measures = Form.Measures;

/// What placement goes by; the defaults are the pools' alone, no biome changing them.
pub const Settings = struct {
    /// Where the patches are, every age's. Its seed also seeds every random draw.
    noise: Fbm = .{ .seed = world.shroom_seed, .scale = 24 },
    /// Hex size of the terrain (centre to corner).
    hex_size: f32 = world.hex_size,
    /// The terrain's height range, which cap tones lean by.
    min_height: f32 = world.min_height,
    max_height: f32 = world.max_height,
    /// Rings of cells per chunk, to tell own cells from others.
    chunk_radius: u32 = world.chunk_radius,
    species: Species.Kind = .steinsopp,
    /// The species' own numbers, by age.
    pools: ShroomPool.Ages = .of(.steinsopp),
    /// What each biome changes: that of an obstacle's cell, for its infants too.
    land: Traits.Map = .{},
    /// Ground kept between a stem and its part's edges, or anything else.
    stem_margin: f32 = 0.1,
    /// Ground kept between two caps, and below a cap over something else.
    cap_margin: f32 = 0.15,

    pub fn of(seeds: world.Seeds, params: *const Params) Settings {
        var s: Settings = .{ .pools = params.shrooms, .land = .of(seeds, params.biomes) };
        s.noise.seed = seeds.shroom;
        return s;
    }
};

/// The ages that `placeObstacles` places, oldest first: the order cells roll and
/// conflicts resolve in.
pub const obstacle_ages = [_]Age{ .ancient, .adult, .youth };

/// Which obstacle ages `cell` rolled, in `obstacle_ages` order.
/// @param rng {*Rng} the cell's own stream (`obstacleRng`), fresh: the rolls are
///   its first draws, so they hold whatever its ground is.
pub fn rolls(s: Settings, cell: Hex, rng: *Rng) [obstacle_ages.len]bool {
    const at = cell.toWorld(s.hex_size);
    const noise = s.noise.sample(at[0], at[1]);
    const traits = s.land.at(cell);
    var out: [obstacle_ages.len]bool = undefined;
    for (&out, obstacle_ages) |*o, age| {
        const pool = s.pools.obstacle(age);
        const here = traits.shroom(age);
        o.* = rng.unit() < pool.odds * here.amount * Fbm.rise(Traits.widened(pool.levels, here.spread), noise);
    }
    return out;
}

/// A cell's own stream, for its obstacle.
pub fn obstacleRng(s: Settings, cell: Hex) Rng {
    // Parts' streams are 0..per_cell.
    return .init(s.noise.seed, cell.key(), Part.per_cell);
}

/// Appends chunk `chunk`'s shrooms to `out`, and removes from `stone_list`
/// the stones at a trunk, under an obstacle or hanging over onto an infant. Part
/// of `props.forChunk`, which then drops the stones a dig clears.
/// @param edits {anytype} has `fn edited(Hex) bool` and
///   `fn original(Hex) ?f32` (`Edits`): parts touching an edited cell grow
///   none, and obstacles are placed on the ground as generated.
/// @param grove {Grove} the trees over the chunk.
/// @param obstacles {[]const Shroom} its obstacles, as `placeObstacles` gives them.
/// @param stone_list {*std.ArrayListUnmanaged(Stone)} the chunk's stones,
///   as `stones.forChunk` gives them with the same edits.
pub fn forChunk(s: Settings, chunk: Chunk, edits: anytype, grove: Grove, obstacles: []const Shroom, stone_list: *std.ArrayListUnmanaged(Stone), gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Shroom)) error{OutOfMemory}!void {
    var kept: usize = 0;
    for (stone_list.items) |st| {
        if (grove.atTrunk(st.center, st.form.reach)) continue;
        if (blocked(s, obstacles, st.center, st.form.reach, st.center.add(st.form.up.scale(st.form.height)).y)) continue;
        stone_list.items[kept] = st;
        kept += 1;
    }
    stone_list.shrinkRetainingCapacity(kept);

    for (obstacles) |b| {
        if (!touches(s, chunk, b.cell, b.part, edits)) try out.append(gpa, b);
    }

    const first = out.items.len;
    for (obstacles) |b| try strays(s, chunk, edits, b, stone_list.items, obstacles, grove, gpa, out, first);

    kept = 0;
    for (stone_list.items) |st| {
        if (overInfant(chunk, st, out.items)) continue;
        stone_list.items[kept] = st;
        kept += 1;
    }
    stone_list.shrinkRetainingCapacity(kept);
}

/// Whether stone `st`, of an own cell of `chunk`, hangs over its part onto
/// an infant in `shrooms` of another part.
fn overInfant(chunk: Chunk, st: Stone, shrooms: []const Shroom) bool {
    const part: Part = .ofCell(chunk, st.cell, st.part);
    if (!stones.hangsOver(part, st)) return false;
    for (shrooms) |sh| {
        if (sh.isObstacle() or (sh.cell.eql(st.cell) and sh.part == st.part)) continue;
        if (sh.center.sub(st.center).length() < sh.reach() + st.form.reach) return true;
    }
    return false;
}

/// Whether a dig of `cell` clears `shroom`: whether its part touches
/// `cell` (`Terrain.partTouches`), as for stones.
/// @param terrain {*const Terrain} holds the shroom's cell; a shroom of a
///   cell that isn't loaded is kept.
pub fn clearedBy(terrain: *const Terrain, cell: Hex, shroom: Shroom) bool {
    return terrain.partTouches(shroom.cell, shroom.part, cell);
}

/// Whether part `index` of own cell `cell` touches an edited cell.
fn touches(s: Settings, chunk: Chunk, cell: Hex, index: u8, edits: anytype) bool {
    return Part.ofCell(chunk, cell, index).touchesEdit(s.hex_size, edits);
}

/// Appends chunk `chunk`'s youth, adults and ancients to `out`, placed on
/// the ground as generated, including those on parts touching an edited
/// cell (`forChunk` drops them).
pub fn placeObstacles(s: Settings, chunk: Chunk, edits: anytype, grove: Grove, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Shroom)) error{OutOfMemory}!void {
    var found: std.ArrayListUnmanaged(Shroom) = .empty;
    defer found.deinit(gpa);
    for (chunk.cells, 0..) |_, i| {
        if (obstacleFor(s, chunk, i, edits, grove)) |b| try found.append(gpa, b);
    }
    // Oldest first, then in cell order; each keeps clear of those before it.
    const first = out.items.len;
    for (obstacle_ages) |age| for (found.items) |b| {
        if (b.form.age != age) continue;
        for (out.items[first..]) |o| {
            if (conflict(s, o, b)) break;
        } else try out.append(gpa, b);
    };
}

/// Whether `b` may not stand where it is beside `a`, which is as old or older.
fn conflict(s: Settings, a: Shroom, b: Shroom) bool {
    const d = a.center.planDistance(b.center);
    if (d >= a.form.cap_reach + b.form.cap_reach + s.cap_margin) return false;
    // Wholly under `a`'s cap, clear of its stem.
    return !(b.topY() <= a.undersideY() - s.cap_margin and d >= a.form.stem_reach + b.reach() + s.stem_margin);
}

/// Whether something at `at` reaching `reach` and topping out at `top_y`
/// is in an obstacle's way: within its stem's reach, or under its cap
/// without room, by the margins of `s`.
pub fn blocked(s: Settings, obstacles: []const Shroom, at: Vec3, reach: f32, top_y: f32) bool {
    for (obstacles) |b| {
        const d = b.center.planDistance(at);
        if (d < b.form.stem_reach + reach + s.stem_margin) return true;
        if (d < b.form.cap_reach + reach and top_y > b.undersideY() - s.cap_margin) return true;
    }
    return false;
}

/// Own cell `i`'s obstacle, if it rolled one that fits.
fn obstacleFor(s: Settings, chunk: Chunk, i: usize, edits: anytype, grove: Grove) ?Shroom {
    const cell = chunk.cells[i].hex();
    var rng = obstacleRng(s, cell);
    const wanted = rolls(s, cell, &rng);
    if (std.mem.indexOfScalar(bool, &wanted, true) == null) return null;
    const parts: CellParts = .of(s.hex_size, chunk, i, edits);
    for (obstacle_ages, wanted) |age, want| {
        if (want) return fitAge(s, chunk, edits, grove, &parts, age, &rng) orelse continue;
    }
    return null;
}

/// An obstacle of `age` on a cell, from up to `tries` spots drawn over its
/// parts by area seen from above, each at its drawn size and then once smaller.
fn fitAge(s: Settings, chunk: Chunk, edits: anytype, grove: Grove, c: *const CellParts, age: Age, rng: *Rng) ?Shroom {
    const pool = s.pools.obstacle(age);
    for (0..pool.tries) |_| {
        const k, const at = c.spot(rng);
        const size = rng.unit();
        for ([_]f32{ size, size * pool.size_step }) |sz| {
            if (place(s, chunk, edits, grove, c, k, age, at, sz, rng)) |b| return b;
        }
    }
    return null;
}

/// An obstacle of `age` at plan point `at` of part `k` of a cell, if it fits.
fn place(s: Settings, chunk: Chunk, edits: anytype, grove: Grove, c: *const CellParts, k: u8, age: Age, at: Vec3, size: f32, rng: *Rng) ?Shroom {
    const pool = s.pools.obstacle(age);
    const part = &c.parts[k];
    const plan = &c.plans[k];
    const n = part.normal();
    if (!s.pools.grows(age, n)) return null;
    var m: Measures = .draw(s.species, age, size, rng);
    const edges = plan.inward(Vec3.up);
    if (!plan.insideBy(&edges, at, m.stem_reach + s.stem_margin)) return null;
    const base: Vec3 = .{ .x = at.x, .y = part.heightAt(n, at.x, at.z), .z = at.z };
    const high = groundUnder(s, chunk, edits, base, m.cap_reach) orelse return null;
    const need = high + pool.clearance - base.y;
    if (need > m.underside) {
        if (need > pool.raise_to) return null;
        m = m.raised(need);
    }
    if (grove.meets(base, m.cap_reach, base.y + m.top)) return null;
    return make(s, age, c.cell, k, base, n, m, rng);
}

/// A shroom of `age` that measures `m`, standing at `base` on part `index`
/// of `cell`, whose normal is `n`. Null if its stem found no outline.
fn make(s: Settings, age: Age, cell: Hex, index: u8, base: Vec3, n: Vec3, m: Measures, rng: *Rng) ?Shroom {
    // Dark caps fill the hollows.
    const lean = (base.y - s.min_height) / (s.max_height - s.min_height);
    return .{
        .form = Form.init(s.species, age, m, lean, rng) orelse return null,
        .cell = cell,
        .part = index,
        .center = base,
        .sink = m.stem_reach * Part.tanSlope(n),
    };
}

/// The highest ground a cap of `reach` centred over `at` can be over: the
/// highest height (as generated) of the cells whose hexagons it reaches.
/// @returns {?f32} null if it reaches a cell that isn't an own cell of `chunk`.
fn groundUnder(s: Settings, chunk: Chunk, edits: anytype, at: Vec3, reach: f32) ?f32 {
    // A hexagon's farthest point is `hex_size` from its centre, and cells
    // `d` steps apart have centres at least `1.5·d·hex_size` apart.
    const far = reach + s.hex_size;
    const own = Hex.fromWorld(at.x, at.z, s.hex_size);
    const rings: u32 = @intFromFloat(@ceil((far + s.hex_size) / (1.5 * s.hex_size)));
    var buf: [Hex.rangeCount(max_rings)]Hex = undefined;
    std.debug.assert(rings <= max_rings);
    var high: f32 = -std.math.inf(f32);
    for (Hex.spiral(own, rings, &buf)) |h| {
        const c = h.toWorld(s.hex_size);
        // A cheap early out before the exact test.
        if (std.math.hypot(c[0] - at.x, c[1] - at.z) > far) continue;
        if (hexagonDistance(c, s.hex_size, at) > reach) continue;
        if (!h.toLowerRes(s.chunk_radius).eql(chunk.coord)) return null;
        const height = edits.original(h) orelse chunk.cells[chunk.cellIndex(h).?].height;
        high = @max(high, height);
    }
    return high;
}

/// Distance seen from above from `p` to the (flat-topped) hexagon of `size`
/// centred at `c`: 0 inside it.
fn hexagonDistance(c: [2]f32, size: f32, p: Vec3) f32 {
    var corners: [6][2]f32 = undefined;
    for (&corners, 0..) |*k, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i));
        k.* = .{ c[0] + size * @cos(a), c[1] + size * @sin(a) };
    }
    var inside = true;
    var nearest = std.math.inf(f32);
    for (corners, 0..) |a, i| {
        const b = corners[(i + 1) % 6];
        const ex = b[0] - a[0];
        const ez = b[1] - a[1];
        const px = p.x - a[0];
        const pz = p.z - a[1];
        // The corners turn one way round the centre: the point is inside
        // while it's on the centre's side of every edge.
        if ((ex * pz - ez * px) * (ex * (c[1] - a[1]) - ez * (c[0] - a[0])) < 0) inside = false;
        const t = std.math.clamp((px * ex + pz * ez) / (ex * ex + ez * ez), 0, 1);
        nearest = @min(nearest, std.math.hypot(px - t * ex, pz - t * ez));
    }
    return if (inside) 0 else nearest;
}

/// Rings `groundUnder` searches at most: enough for a cap of up to 1.5
/// hex sizes (the largest the species draws).
const max_rings = 4;
comptime {
    for (Species.steinsopp.ages.values) |a| std.debug.assert(a.cap_reach[1] <= 1.5 * world.hex_size);
}

/// Appends the infants round obstacle `b` to `out`, but those on a part touching
/// an edit. Each spot draws from a stream of its own, and an infant keeps clear
/// of its own part's stones and infants alone, so one left out moves no other.
/// @param all_stones {[]const Stone} the chunk's stones.
/// @param obstacles {[]const Shroom} every obstacle of the chunk (`placeObstacles`).
/// @param first {usize} the chunk's first infant in `out`.
fn strays(s: Settings, chunk: Chunk, edits: anytype, b: Shroom, all_stones: []const Stone, obstacles: []const Shroom, grove: Grove, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Shroom), first: usize) error{OutOfMemory}!void {
    const pool = &s.pools.infant;
    const here = s.land.at(b.cell).shroom(.infant);
    // After the obstacle's own stream.
    var rng: Rng = .init(s.noise.seed, b.cell.key(), Part.per_cell + 1);
    const most: u32 = @intFromFloat(@round(@as(f32, @floatFromInt(pool.ring_max)) * here.amount));
    const scatter = @max(0, pool.ring_scatter + here.spread);
    for (0..rng.index(most + 1)) |_| {
        var spot: Rng = .{ .inner = .init(rng.inner.next()) };
        const size = std.math.pow(f32, spot.unit(), pool.small_bias);
        const margin = spot.range(.{ 0, pool.max_margin });
        const angle = spot.range(.{ 0, std.math.tau });
        const d = b.form.stem_reach + margin + spot.unit() * scatter;
        const xz: [2]f32 = .{ b.center.x + d * @cos(angle), b.center.z + d * @sin(angle) };
        const g = CellParts.groundAt(s.hex_size, chunk, edits, xz) orelse continue;
        const part: Part = .ofCell(chunk, g.cell, g.part);
        if (part.touchesEdit(s.hex_size, edits)) continue;
        const n = part.normal();
        if (!s.pools.grows(.infant, n)) continue;
        const edges = part.inward(n);
        const m = for ([_]f32{ size, size * pool.size_step }) |sz| {
            const m: Measures = .draw(s.species, .infant, sz, &spot);
            const reach = m.reach();
            if (part.insideBy(&edges, g.at, reach) and clear(g, reach, margin, all_stones, out.items[first..]) and
                !blocked(s, obstacles, g.at, reach, g.at.y + m.top) and !grove.atTrunk(g.at, reach)) break m;
        } else continue;
        try out.append(gpa, make(s, .infant, g.cell, g.part, g.at, n, m, &spot) orelse continue);
    }
}

/// Whether an infant at `g` of `reach` and `margin` keeps clear of the stones
/// and infants on its part.
fn clear(g: CellParts.Ground, reach: f32, margin: f32, all_stones: []const Stone, infants: []const Shroom) bool {
    for (all_stones) |o| {
        if (o.part != g.part or !o.cell.eql(g.cell)) continue;
        if (g.at.sub(o.center).length() < reach + o.form.reach + @max(margin, o.margin)) return false;
    }
    for (infants) |o| {
        if (o.part != g.part or !o.cell.eql(g.cell)) continue;
        if (g.at.sub(o.center).length() < reach + o.reach() + margin) return false;
    }
    return true;
}

const testing = std.testing;
const test_data = @import("test_data.zig");

const stones = @import("stones.zig");
const NoEdits = test_data.NoEdits;

/// One dug cell; `height` is its height before the dig.
const OneDig = struct {
    cell: Hex,
    height: f32,
    pub fn edited(d: OneDig, h: Hex) bool {
        return h.eql(d.cell);
    }
    pub fn original(d: OneDig, h: Hex) ?f32 {
        return if (h.eql(d.cell)) d.height else null;
    }
};

const Placed = @import("props.zig").Placed;

/// `chunk`'s props with no trees over it and no biome's traits.
fn build(chunk: Chunk, edits: anytype) !Placed {
    return buildBy(&.neutral, chunk, edits);
}

fn buildBy(params: *const Params, chunk: Chunk, edits: anytype) !Placed {
    var p: Placed = .{};
    errdefer p.deinit(testing.allocator);
    try @import("props.zig").forChunk(.{}, params, chunk, edits, &.empty, .none, testing.allocator, &p);
    return p;
}

test "rarity: youth are common, then adults, ancients" {
    const s: Settings = .{};
    // 40 chunks' worth of cells.
    var buf: [Hex.rangeCount(40)]Hex = undefined;
    const cells = Hex.spiral(.zero, 40, &buf);
    var first: [obstacle_ages.len]f32 = @splat(0);
    for (cells) |c| {
        var rng = obstacleRng(s, c);
        for (rolls(s, c, &rng), 0..) |r, k| if (r) {
            first[k] += 1;
            break;
        };
    }
    const per_chunk = @as(f32, @floatFromInt(Hex.rangeCount(s.chunk_radius))) / @as(f32, @floatFromInt(cells.len));
    const youth = first[2] * per_chunk;
    const adult = first[1] * per_chunk;
    const ancient = first[0] * per_chunk;
    try testing.expect(youth > adult and adult > ancient and ancient > 0);
    // Rolled, before any spot is tried. Fewer fit (see the next test), for
    // about 6 youth, 1.5 adults and 1/3 of an ancient a chunk.
    try testing.expect(youth > 5 and youth < 12);
    try testing.expect(adult > 1.2 and adult < 3.5);
    try testing.expect(ancient > 0.8 and ancient < 2);
}

test "the older the shroom, the fewer cells it fits" {
    const s: Settings = .{};
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var fits: [obstacle_ages.len]usize = @splat(0);
    for (obstacle_ages, &fits) |age, *n| {
        for (chunk.cells, 0..) |c, i| {
            var rng = Rng.init(99, c.hex().key(), 0);
            if (fitAge(s, chunk, NoEdits{}, .none, &CellParts.of(s.hex_size, chunk, i, NoEdits{}), age, &rng) != null) n.* += 1;
        }
    }
    // Ancients need a cell well inside the chunk with a big top, and room
    // over the ground round it; about a quarter of cells.
    try testing.expect(fits[0] > 15 and fits[0] < fits[1] and fits[1] < fits[2]);
}

test "the fixture's shrooms: the same each build, where their rules allow" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var a = try build(chunk, NoEdits{});
    defer a.deinit(testing.allocator);
    var b = try build(chunk, NoEdits{});
    defer b.deinit(testing.allocator);
    try testing.expectEqualSlices(Shroom, a.shrooms.items, b.shrooms.items);
    try testing.expectEqualSlices(Stone, a.stones.items, b.stones.items);

    const s: Settings = .{};
    var counts: [4]usize = @splat(0);
    for (a.shrooms.items, 0..) |sh, i| {
        counts[@backingInt(sh.form.age)] += 1;
        const cap_reach = Species.of(s.species).look(sh.form.age).cap_reach;
        const part = Part.ofCell(chunk, sh.cell, sh.part);
        const n = part.normal();
        try testing.expect(s.pools.grows(sh.form.age, n));
        // On the part, upright.
        try testing.expectApproxEqAbs(part.heightAt(n, sh.center.x, sh.center.z), sh.center.y, 1e-3);
        try testing.expectApproxEqAbs(sh.form.stem_reach * Part.tanSlope(n), sh.sink, 1e-5);
        try testing.expect(sh.form.underside < sh.form.top and sh.form.underside > 0);
        try testing.expect(sh.form.cap_reach >= cap_reach[0] and sh.form.cap_reach <= cap_reach[1]);
        if (sh.isObstacle()) {
            var flat = part;
            for (flat.corners[0..flat.n]) |*c| c.y = 0;
            const edges = flat.inward(Vec3.up);
            try testing.expect(flat.insideBy(&edges, sh.center, sh.form.stem_reach + s.stem_margin - 1e-4));
            const high = groundUnder(s, chunk, NoEdits{}, sh.center, sh.form.cap_reach).?;
            try testing.expect(sh.undersideY() >= high + s.pools.obstacle(sh.form.age).clearance - 1e-4);
            for (a.shrooms.items[i + 1 ..]) |o| {
                if (!o.isObstacle()) continue;
                const older, const younger = if (@backingInt(sh.form.age) >= @backingInt(o.form.age)) .{ sh, o } else .{ o, sh };
                try testing.expect(!conflict(s, older, younger));
            }
        } else {
            try testing.expect(part.insideBy(&part.inward(n), sh.center, sh.reach() * 0.999));
            // Clear of every stone, its own part's or hanging over from another.
            for (a.stones.items) |st| {
                try testing.expect(sh.center.sub(st.center).length() >= sh.reach() + st.form.reach - 1e-4);
            }
        }
    }
    // Every stone and infant is out of the obstacles' way.
    var obstacles: std.ArrayListUnmanaged(Shroom) = .empty;
    defer obstacles.deinit(testing.allocator);
    for (a.shrooms.items) |sh| if (sh.isObstacle()) try obstacles.append(testing.allocator, sh);
    for (a.stones.items) |st| try testing.expect(!blocked(s, obstacles.items, st.center, st.form.reach, st.center.add(st.form.up.scale(st.form.height)).y));
    for (a.shrooms.items) |sh| if (!sh.isObstacle()) try testing.expect(!blocked(s, obstacles.items, sh.center, sh.reach(), sh.topY()));
    try testing.expect(counts[1] + counts[2] + counts[3] > 2);
}

test "infants cluster round obstacles: at most ring_max each, near a stem" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var a = try build(chunk, NoEdits{});
    defer a.deinit(testing.allocator);
    const s: Settings = .{};
    const pool = &s.pools.infant;
    var obstacles: std.ArrayListUnmanaged(Shroom) = .empty;
    defer obstacles.deinit(testing.allocator);
    for (a.shrooms.items) |sh| if (sh.isObstacle()) try obstacles.append(testing.allocator, sh);
    var n: usize = 0;
    for (a.shrooms.items) |sh| {
        if (sh.isObstacle()) continue;
        n += 1;
        try testing.expect(!blocked(s, obstacles.items, sh.center, sh.reach(), sh.topY()));
        for (obstacles.items) |b| {
            if (b.center.planDistance(sh.center) <= b.form.stem_reach + pool.max_margin + pool.ring_scatter + sh.reach()) break;
        } else return error.TestUnexpectedResult;
    }
    try testing.expect(n > 0 and n <= pool.ring_max * obstacles.items.len);
}

test "an infant's parent dug away keeps its strays" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var plain = try build(chunk, NoEdits{});
    defer plain.deinit(testing.allocator);
    const s: Settings = .{};
    const parent = for (plain.shrooms.items) |sh| {
        if (sh.isObstacle()) break sh;
    } else return error.TestUnexpectedResult;
    const height = chunk.cells[chunk.cellIndex(parent.cell).?].height;
    const dug, const cells, const tris = try dugCopy(chunk, parent.cell, 1);
    defer testing.allocator.free(cells);
    defer testing.allocator.free(tris);
    const edit: OneDig = .{ .cell = parent.cell, .height = height };
    var after = try build(dug, edit);
    defer after.deinit(testing.allocator);
    // Each list's infants off the dug parts are in the other.
    var kept: usize = 0;
    for ([_][]const Shroom{ plain.shrooms.items, after.shrooms.items }, [_][]const Shroom{ after.shrooms.items, plain.shrooms.items }) |from, in| {
        for (from) |sh| {
            if (sh.isObstacle() or touches(s, chunk, sh.cell, sh.part, edit)) continue;
            kept += 1;
            for (in) |o| {
                if (std.meta.eql(o, sh)) break;
            } else return error.TestUnexpectedResult;
        }
    }
    try testing.expect(kept > 0);
}

test "shrooms keep clear of trunks: an obstacle's and an infant's spot taken by one" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var plain = try build(chunk, NoEdits{});
    defer plain.deinit(testing.allocator);
    // An infant out of reach of every obstacle's cap, and an obstacle of another cell.
    const thin = 0.05;
    const stray = for (plain.shrooms.items) |sh| {
        if (sh.isObstacle()) continue;
        for (plain.shrooms.items) |b| {
            if (b.isObstacle() and b.center.planDistance(sh.center) < thin + b.form.cap_reach + 0.1) break;
        } else break sh;
    } else return error.TestUnexpectedResult;
    const parent = for (plain.shrooms.items) |b| {
        if (b.isObstacle() and b.center.planDistance(stray.center) > 3) break b;
    } else return error.TestUnexpectedResult;
    // Thin trunks with no crown, standing just there.
    var woods: test_data.Woods = try .init(test_data.wooded);
    defer woods.deinit();
    var two: [2]@import("trees.zig").Planted = .{ woods.list.items[0], woods.list.items[0] };
    for (&two, [_]Vec3{ parent.center, stray.center }) |*t, at| {
        t.tree.base = at;
        t.tree.radius = thin;
        t.shape.reach = 0;
    }
    const grove: Grove = .{ .trees = &two };
    var p: Placed = .{};
    defer p.deinit(testing.allocator);
    try @import("props.zig").forChunk(.{}, &.neutral, chunk, NoEdits{}, &.empty, grove, testing.allocator, &p);
    for (p.shrooms.items) |sh| try testing.expect(!grove.meets(sh.center, sh.reach(), sh.topY()));
    try testing.expect(p.shrooms.items.len > 0);
}

/// `chunk` with `cell` dug `depth` lower, as apicult would build it: every
/// vertex on the cell's top drops. Free with `testing.allocator`.
fn dugCopy(chunk: Chunk, cell: Hex, depth: f32) !struct { Chunk, []Chunk.Cell, []Chunk.Tri } {
    const cells = try testing.allocator.alloc(Chunk.Cell, chunk.cells.len);
    errdefer testing.allocator.free(cells);
    const tris = try testing.allocator.alloc(Chunk.Tri, chunk.tris.len);
    for (cells, chunk.cells) |*c, o| {
        c.* = o;
        if (o.hex().eql(cell)) c.height -= depth;
    }
    for (tris, chunk.tris) |*t, o| {
        t.* = o;
        for ([_]*Vec3{ &t.a, &t.b, &t.c }) |v| {
            if (Hex.fromWorld(v.x, v.z, world.hex_size).eql(cell)) v.y -= depth;
        }
    }
    var dug = chunk;
    dug.cells = cells;
    dug.tris = tris;
    return .{ dug, cells, tris };
}

test "a dig only takes away: the shrooms whose parts touch it, the stones it clears" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var before = try build(chunk, NoEdits{});
    defer before.deinit(testing.allocator);
    const s: Settings = .{};
    // Dig each obstacle's cell and its neighbours.
    var digs: std.ArrayListUnmanaged(Hex) = .empty;
    defer digs.deinit(testing.allocator);
    for (before.shrooms.items) |sh| if (sh.isObstacle()) {
        try digs.append(testing.allocator, sh.cell);
        for (sh.cell.neighbors()) |n| if (chunk.cellIndex(n) != null) try digs.append(testing.allocator, n);
    };
    try testing.expect(digs.items.len > 0);
    var cleared: usize = 0;
    for (digs.items) |cell| {
        const height = chunk.cells[chunk.cellIndex(cell).?].height;
        const dug, const cells, const tris = try dugCopy(chunk, cell, 1);
        defer testing.allocator.free(cells);
        defer testing.allocator.free(tris);
        const edit: OneDig = .{ .cell = cell, .height = height };
        var after = try build(dug, edit);
        defer after.deinit(testing.allocator);
        // What's left is what was there, less what stood on parts touching the dig.
        var expect: std.ArrayListUnmanaged(Shroom) = .empty;
        defer expect.deinit(testing.allocator);
        for (before.shrooms.items) |sh| {
            if (touches(s, chunk, sh.cell, sh.part, edit)) cleared += 1 else try expect.append(testing.allocator, sh);
        }
        try testing.expectEqualSlices(Shroom, expect.items, after.shrooms.items);
        var expect_stones: std.ArrayListUnmanaged(Stone) = .empty;
        defer expect_stones.deinit(testing.allocator);
        for (before.stones.items) |st| {
            const part = Part.ofCell(chunk, st.cell, st.part);
            if (!stones.clears(s.hex_size, part, st, cell)) try expect_stones.append(testing.allocator, st);
        }
        try testing.expectEqualSlices(Stone, expect_stones.items, after.stones.items);
    }
    try testing.expect(cleared > 0);
}

test "clearedBy: a dig clears the shrooms whose parts touch it, as a fresh build drops them" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain: Terrain = .init(testing.allocator, world.chunk_radius, world.hex_size);
    defer terrain.deinit();
    try terrain.insert(chunk);
    var b = try build(chunk, NoEdits{});
    defer b.deinit(testing.allocator);
    const s: Settings = .{};
    for (b.shrooms.items) |sh| {
        try testing.expect(clearedBy(&terrain, sh.cell, sh));
        for (sh.cell.neighbors()) |n| {
            const edit: OneDig = .{ .cell = n, .height = 0 };
            try testing.expectEqual(touches(s, chunk, sh.cell, sh.part, edit), clearedBy(&terrain, n, sh));
        }
        try testing.expect(!clearedBy(&terrain, sh.cell.add(.{ .q = 2, .r = 0 }), sh));
    }
}
