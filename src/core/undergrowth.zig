//! Where the undergrowth stands: young plants of ten species, on any ground, hex
//! tops, gap quads and junctions alike. They keep the trees (`trees`) company:
//! every tree draws a few, scattered round its trunk or in a clump beside the
//! one before, so between close trees they mingle and open ground stays open.
//! Placed after the trees, the stones and the shrooms: a plant keeps clear of
//! trunks, low branches and obstacle shrooms (a shorter one may fit where a tall one
//! doesn't), and only the pebbles and infant shrooms right under its stem give way.
//!
//! What grows on a spot is drawn by the species' weights there (`Kind`): which
//! tree it keeps company, how high the ground, how steep, and a noise of the
//! species' own, so the plants of a neighbourhood are mostly of a few kinds.
//!
//! A tree's draws depend on its cell alone, so every chunk near it works out the
//! same spots, and the one that owns the ground under a spot grows the plant. That
//! goes for a biome's changes too (`Traits.YoungTrees`): they are those of the
//! tree's cell, not of the ground the plant stands on.
//!
//! **Digs only take plants away**, as for shrooms: they're placed on the
//! ground as generated, against trees and obstacle shrooms as generated, and those
//! on a part that touches a dug cell are left out (`clearedBy`). They stand
//! upright, on slopes too. They block neither the walker, who only wades slower
//! (`Brush`), nor a dig, and the aim ray passes them.

// ---- Tuning: change these to change the undergrowth. ----

/// The world's own numbers, before a biome changes them (`Traits.YoungTrees`).
pub const Pool = struct {
    /// Plants a tree draws, from the fewest to the most, every number as likely.
    /// Nearly all find room: this comes to about twice as many plants as trees.
    companions: [2]u32 = .{ 0, 4 },
    /// How far from its tree's trunk a plant stands, m; near is likelier per m².
    round_trunk: [2]f32 = .{ 0.8, 10 },
    /// Odds that it stands beside its tree's plant before it instead, and how far, m.
    clump: f32 = 0.5,
    beside: [2]f32 = .{ 0.8, 2.6 },
    /// Size of one species' patches, m, and the noise levels they lie between.
    patch_scale: f32 = 60,
    patch_levels: [2]f32 = .{ 0.4, 0.62 },
    /// What is left of a species' weight outside its patches.
    between_patches: f32 = 0.06,
    /// The heights that count as low and high ground (`Kind.low`, `Kind.high`), m.
    low_to_high: [2]f32 = .{ 2, 22 },
    /// How rare tall ones are: 1 makes every height as likely, more favours low.
    height_bias: f32 = 1.4,
    /// How tall a plant may be next to the tree it keeps company, unless its species
    /// is taller than that at its least.
    most_of_tree: f32 = 0.5,
    /// Heights tried under branches, from the one drawn down to the species' least.
    height_tries: u32 = 4,
    /// How near two plants may stand, as a share of both their reaches.
    crowding: f32 = 0.45,

    pub const ranges = .{
        .companions = [2]f32{ 0, 20 },
        .round_trunk = [2]f32{ 0, farthest },
        .clump = [2]f32{ 0, 1 },
        .beside = [2]f32{ 0, farthest },
        .patch_scale = [2]f32{ 5, 500 },
        .patch_levels = [2]f32{ 0, 1 },
        .between_patches = [2]f32{ 0, 1 },
        .low_to_high = [2]f32{ 0, world.max_height },
        .height_bias = [2]f32{ 0.2, 5 },
        .most_of_tree = [2]f32{ 0, 1 },
        .height_tries = [2]f32{ 2, 8 },
        .crowding = [2]f32{ 0, 1 },
    };
    pub const brief = "Where young plants grow: how many a tree draws, how far round its trunk in m, each species' patches, how near two may stand";
};

/// The farthest a plant stands from its tree's trunk, m.
pub const farthest: f32 = 14;
/// Seeds tried for a plant before it is left out.
pub const max_seeds: u32 = 4;
/// Steps round the player's spawn cell with no plant.
pub const spawn_clear_rings: u32 = 1;
/// A plant shows out to `PropMesh.cull_per_metre` × this share of its height.
pub const cull_size: f32 = 0.4;
/// The eye is this near, m, when plants show all their twigs and needles.
pub const near_distance: f32 = 15;
/// How much light a plant takes, from the darkest to the lightest one.
pub const shade_range: [2]f32 = .{ 0.86, 1.04 };

/// Where a species grows, and how.
pub const Kind = struct {
    species: Species,
    /// How tall over the ground, m.
    height: [2]f32,
    /// About how far it reaches from its stem at most, over its height:
    /// flora.rs's `max_reach`, which gen-ffi keeps the same (`species.tsv`).
    reach: f32,
    /// How much of its bare stem is under ground: a bush forks right over it.
    buried: f32 = 0,
    /// The steepest ground it takes, in degrees.
    steepest: f32,
    /// Its weight among the species: by a pine and by a broadleaf,
    pine: f32,
    broadleaf: f32,
    /// times that on low ground and on high.
    low: f32,
    high: f32,
};

/// The young species, in the order of `TreeShape.Species`, from `first_young` on.
pub const kinds = [_]Kind{
    .{ .species = .young_pine, .height = .{ 1.2, 3.6 }, .reach = 0.7, .steepest = 45, .pine = 1.6, .broadleaf = 0.3, .low = 0.4, .high = 1.6 },
    .{ .species = .crooked_pine, .height = .{ 1.2, 3.2 }, .reach = 0.8, .steepest = 65, .pine = 1.1, .broadleaf = 0.3, .low = 0.2, .high = 1.6 },
    .{ .species = .juniper, .height = .{ 0.8, 1.9 }, .reach = 0.8, .buried = 0.85, .steepest = 55, .pine = 1.2, .broadleaf = 0.4, .low = 0.6, .high = 1.2 },
    .{ .species = .creeper, .height = .{ 0.4, 0.8 }, .reach = 2.5, .buried = 0.85, .steepest = 75, .pine = 1, .broadleaf = 0.4, .low = 0.5, .high = 1.5 },
    .{ .species = .sapling, .height = .{ 1.6, 4 }, .reach = 0.8, .steepest = 45, .pine = 0.3, .broadleaf = 1.7, .low = 1.3, .high = 0.4 },
    .{ .species = .whip, .height = .{ 1.3, 3.2 }, .reach = 0.6, .steepest = 50, .pine = 0.4, .broadleaf = 1.3, .low = 1.2, .high = 0.4 },
    .{ .species = .bush, .height = .{ 0.8, 1.8 }, .reach = 1.3, .buried = 0.85, .steepest = 55, .pine = 0.6, .broadleaf = 1, .low = 1.1, .high = 0.6 },
    .{ .species = .willow, .height = .{ 1, 2.3 }, .reach = 1.2, .buried = 0.85, .steepest = 50, .pine = 0.3, .broadleaf = 0.9, .low = 1.3, .high = 0.2 },
    .{ .species = .herb, .height = .{ 0.6, 1.6 }, .reach = 0.8, .steepest = 65, .pine = 0.8, .broadleaf = 1, .low = 1, .high = 0.8 },
    .{ .species = .tuft, .height = .{ 0.4, 1 }, .reach = 2, .buried = 0.9, .steepest = 75, .pine = 1, .broadleaf = 1, .low = 1, .high = 1.1 },
};

// ---------------------------------------------------------

const std = @import("std");
const CellParts = @import("CellParts.zig");
const Chunk = @import("Chunk.zig");
const Fbm = @import("Fbm.zig");
const Hex = @import("Hex.zig");
const Params = @import("Params.zig");
const Part = @import("Part.zig");
const Plant = @import("Plant.zig");
const Rng = @import("geom").Rng;
const Shroom = @import("Shroom.zig");
const Stone = @import("Stone.zig");
const Terrain = @import("Terrain.zig");
const Traits = @import("Traits.zig");
const Tree = @import("Tree.zig");
const TreeShape = @import("TreeShape.zig");
const Vec3 = @import("geom").Vec3;
const shrooms = @import("shrooms.zig");
const trees = @import("trees.zig");
const world = @import("world.zig");
const Species = TreeShape.Species;

comptime {
    std.debug.assert(kinds.len == Species.count - Species.first_young);
    for (kinds, Species.first_young..) |k, i| std.debug.assert(@backingInt(k.species) == i);
}

/// How `species`, a young one, grows.
pub fn kindOf(species: Species) *const Kind {
    return &kinds[@backingInt(species) - Species.first_young];
}

/// What placement goes by; the defaults are the pool's alone, no
/// biome changing them.
pub const Settings = struct {
    /// The first species' patches' seed; each later one's is `patch_octaves` on.
    /// It also seeds every random draw.
    seed: u32 = world.undergrowth_seed,
    hex_size: f32 = world.hex_size,
    pool: Pool = .{},
    /// What each biome changes; a plant goes by that of its tree's cell.
    land: Traits.Map = .{},

    pub fn of(seeds: world.Seeds, params: *const Params) Settings {
        return .{ .seed = seeds.undergrowth, .pool = params.young_trees, .land = .{ .biomes = .{ .seed = seeds.biome }, .table = params.biomes } };
    }

    /// What grows at `at`, by a tree of species `by`, on ground whose slope has
    /// the tangent `slope`, for a draw `u` in `0..1`.
    fn speciesAt(s: Settings, by: Species, at: Vec3, slope: f32, u: f32) ?Species {
        const high = std.math.clamp((at.y - s.pool.low_to_high[0]) / (s.pool.low_to_high[1] - s.pool.low_to_high[0]), 0, 1);
        var weights: [kinds.len]f32 = @splat(0);
        for (kinds, &weights, 0..) |k, *w, i| {
            if (slope <= @tan(std.math.degreesToRadians(k.steepest))) {
                const patch: Fbm = .{ .seed = s.seed +% @as(u32, @intCast(i * patch_octaves)), .scale = s.pool.patch_scale, .octaves = patch_octaves };
                const thick = std.math.lerp(s.pool.between_patches, 1, patch.level(s.pool.patch_levels, at.x, at.z));
                w.* = (if (by == .pine) k.pine else k.broadleaf) * std.math.lerp(k.low, k.high, high) * thick;
            }
        }
        const i = Rng.weighted(&weights, u) orelse return null; // too steep for all of them
        return kinds[i].species;
    }
};
const patch_octaves = 2;

comptime {
    // No other noise's seed among the patches'.
    const seeds: world.Seeds = .{};
    for (@typeInfo(world.Seeds).@"struct".field_names) |name| {
        const past = @field(seeds, name) -% seeds.undergrowth;
        std.debug.assert(past == 0 or past >= kinds.len * patch_octaves);
    }
    // A chunk knows every tree (`trees.cellsOver`) whose plants may stand on it:
    // a cell's parts reach at most a cell's width over its middle.
    std.debug.assert(farthest + 2 * world.hex_size <= 1.5 * world.hex_size * (trees.outer_rings + 1));
}

/// Places chunk `chunk`'s plants, clear of `grove` and `obstacles`, and takes the
/// stones and infant shrooms under their stems out of `stone_list` and
/// `shroom_list`. Part of `props.forChunk`.
/// @param edits {anytype} has `fn edited(Hex) bool` and `fn original(Hex) ?f32`
///   (`Edits`).
/// @param grove {trees.Grove} the trees over the chunk.
/// @param obstacles {[]const Shroom} its obstacle shrooms (`shrooms.placeObstacles`), those on
///   dug ground too.
/// @param out {*std.ArrayListUnmanaged(Plant)} empty; gets the plants.
pub fn forChunk(s: Settings, chunk: Chunk, edits: anytype, grove: trees.Grove, obstacles: []const Shroom, stone_list: *std.ArrayListUnmanaged(Stone), shroom_list: *std.ArrayListUnmanaged(Shroom), gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Plant)) error{OutOfMemory}!void {
    std.debug.assert(out.items.len == 0);
    for (grove.trees) |t| {
        var spots: Spots = .init(&s, t.tree);
        while (spots.next()) |spot| {
            const ground = groundAt(s, chunk, edits, spot.xz) orelse continue;
            if (ground.cell.distance(.zero) <= spawn_clear_rings) continue;
            var rng = spot.rng;
            var p = plantOn(s, t, ground, &rng) orelse continue;
            if (fitted(&s.pool, &p, grove, obstacles, out.items)) try out.append(gpa, p);
        }
    }
    var kept: usize = 0;
    for (stone_list.items) |st| {
        if (underStem(out.items, st.center, st.form.reach)) continue;
        stone_list.items[kept] = st;
        kept += 1;
    }
    stone_list.shrinkRetainingCapacity(kept);
    kept = 0;
    for (shroom_list.items) |sh| {
        if (!sh.isObstacle() and underStem(out.items, sh.center, sh.reach())) continue;
        shroom_list.items[kept] = sh;
        kept += 1;
    }
    shroom_list.shrinkRetainingCapacity(kept);
    // Last, so that a dig only takes plants away.
    kept = 0;
    for (out.items) |p| {
        if (Part.ofCell(chunk, p.cell, p.part).touchesEdit(s.hex_size, edits)) continue;
        out.items[kept] = p;
        kept += 1;
    }
    out.shrinkRetainingCapacity(kept);
}

/// The spots round one tree, the same whichever chunk asks.
const Spots = struct {
    s: *const Settings,
    tree: Tree,
    /// Its biome's.
    traits: Traits.YoungTrees,
    left: u32,
    n: u8 = 0,
    before: ?[2]f32 = null,

    fn init(s: *const Settings, tree: Tree) Spots {
        var rng: Rng = .init(s.seed, tree.cell.key(), 0);
        const traits = s.land.at(tree.cell).young_trees;
        const fewest = times(s.pool.companions[0], traits.amount);
        const most = @max(fewest, times(s.pool.companions[1], traits.amount));
        const n = fewest + @as(u32, @intCast(rng.index(most - fewest + 1)));
        return .{ .s = s, .tree = tree, .traits = traits, .left = n };
    }

    fn times(n: u32, amount: f32) u32 {
        return @round(@as(f32, @floatFromInt(n)) * amount);
    }

    /// The next spot, and the stream its plant is drawn from.
    fn next(it: *Spots) ?struct { xz: [2]f32, rng: Rng } {
        if (it.left == 0) return null;
        it.left -= 1;
        it.n += 1;
        var rng: Rng = .init(it.s.seed, it.tree.cell.key(), it.n);
        const trunk: [2]f32 = .{ it.tree.base.x, it.tree.base.z };
        const angle = rng.range(.{ 0, std.math.tau });
        const u = rng.unit();
        const pool = &it.s.pool;
        const by_last = rng.unit() < pool.clump;
        const from_bark = @max(0, std.math.lerp(pool.round_trunk[0], pool.round_trunk[1], u) + it.traits.spread);
        var xz = stepFrom(trunk, angle, @min(it.tree.radius + from_bark, farthest));
        if (by_last) if (it.before) |last| {
            const near = stepFrom(last, angle, std.math.lerp(pool.beside[0], pool.beside[1], u));
            if (std.math.hypot(near[0] - trunk[0], near[1] - trunk[1]) <= farthest) xz = near;
        };
        it.before = xz;
        return .{ .xz = xz, .rng = rng };
    }

    fn stepFrom(from: [2]f32, angle: f32, d: f32) [2]f32 {
        return .{ from[0] + d * @cos(angle), from[1] + d * @sin(angle) };
    }
};

/// A spot of ground: the cell and its part it is on, its height as generated.
const Ground = struct { cell: Hex, part: u8, at: Vec3, slope: f32 };

/// The chunk's own ground under `xz`, or null where it is another's, or nobody's:
/// the seams between chunks.
fn groundAt(s: Settings, chunk: Chunk, edits: anytype, xz: [2]f32) ?Ground {
    // A gap belongs to one of the cells it lies between.
    const home = Hex.fromWorld(xz[0], xz[1], s.hex_size);
    for ([_]Hex{home} ++ home.neighbors()) |cell| {
        const i = chunk.cellIndex(cell) orelse continue;
        const c: CellParts = .of(s.hex_size, chunk, i, edits);
        const k = c.partAt(xz[0], xz[1]) orelse continue;
        const n = c.parts[k].normal();
        return .{ .cell = cell, .part = k, .at = .{ .x = xz[0], .y = c.parts[k].heightAt(n, xz[0], xz[1]), .z = xz[1] }, .slope = Part.tanSlope(n) };
    }
    return null;
}

/// The plant drawn for a spot by tree `by`, as tall as it would be under open sky.
fn plantOn(s: Settings, by: trees.Planted, g: Ground, rng: *Rng) ?Plant {
    const species = s.speciesAt(by.shape.species, g.at, g.slope, rng.unit()) orelse return null;
    const kind = kindOf(species);
    // The young don't outgrow the old: this matters by small trees only.
    const tallest = std.math.clamp(s.pool.most_of_tree * by.shape.height * by.tree.radius, kind.height[0], kind.height[1]);
    const height = std.math.lerp(kind.height[0], tallest, std.math.pow(f32, rng.unit(), s.pool.height_bias));
    return .{
        .species = species,
        .seed = @truncate(rng.inner.next()),
        .cell = g.cell,
        .part = g.part,
        .at = g.at,
        .slope = g.slope,
        .height = height,
        .turn = @intCast(rng.index(Tree.turns)),
        .shade = rng.range(shade_range),
    };
}

/// Makes `p` as much shorter as it takes to fit in.
/// @returns {bool} whether it `fits` then.
fn fitted(pool: *const Pool, p: *Plant, grove: trees.Grove, obstacles: []const Shroom, before: []const Plant) bool {
    const least = kindOf(p.species).height[0];
    const drawn = p.height;
    for (0..pool.height_tries) |i| {
        p.height = std.math.lerp(drawn, least, @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(pool.height_tries - 1)));
        if (fits(pool.crowding, p.*, grove, obstacles, before)) return true;
    }
    return false;
}

/// Whether `p` is clear of the trees, the obstacle shrooms and the plants before it.
fn fits(crowding: f32, p: Plant, grove: trees.Grove, obstacles: []const Shroom, before: []const Plant) bool {
    const top = p.at.y + p.height;
    // Leaves may mingle; stems and most of a crown may not.
    const core_reach = p.reach() / 2;
    if (shrooms.blocked(.{ .stem_margin = 0, .cap_margin = 0 }, obstacles, p.at, core_reach, top)) return false;
    for (before) |o| if (o.at.planDistance(p.at) < crowding * (o.reach() + p.reach())) return false;
    return !grove.meets(p.at, core_reach, top);
}

/// Bare ground round a stem, m.
const stem_room: f32 = 0.06;

/// Whether one of `plants` has its stem in a prop at `center` reaching `reach`.
fn underStem(plants: []const Plant, center: Vec3, reach: f32) bool {
    for (plants) |p| if (p.at.planDistance(center) < reach + stem_room) return true;
    return false;
}

/// Whether a dig of `cell` clears `plant`: whether its part touches `cell`, as
/// for stones.
pub fn clearedBy(terrain: *const Terrain, cell: Hex, plant: Plant) bool {
    return terrain.partTouches(plant.cell, plant.part, cell);
}

const testing = std.testing;
const Biomes = @import("Biomes.zig");
const test_data = @import("test_data.zig");
const stones = @import("stones.zig");

/// Many plants round each tree.
const everywhere_thick: Settings = .{ .pool = .{ .companions = .{ 12, 12 } } };

const Placed = struct {
    stones: std.ArrayListUnmanaged(Stone) = .empty,
    shrooms: std.ArrayListUnmanaged(Shroom) = .empty,
    obstacles: std.ArrayListUnmanaged(Shroom) = .empty,
    plants: std.ArrayListUnmanaged(Plant) = .empty,

    fn of(s: Settings, woods: *const test_data.Woods, edits: anytype) !Placed {
        const chunk = try Chunk.parse(test_data.chunk_bytes);
        var p: Placed = .{};
        errdefer p.deinit();
        const grove = woods.grove();
        try stones.forChunk(.{}, chunk, edits, testing.allocator, &p.stones);
        try shrooms.placeObstacles(.{}, chunk, edits, grove, testing.allocator, &p.obstacles);
        try shrooms.forChunk(.{}, chunk, edits, grove, p.obstacles.items, &p.stones, testing.allocator, &p.shrooms);
        try forChunk(s, chunk, edits, grove, p.obstacles.items, &p.stones, &p.shrooms, testing.allocator, &p.plants);
        return p;
    }

    fn deinit(p: *Placed) void {
        inline for (.{ &p.stones, &p.shrooms, &p.obstacles, &p.plants }) |l| l.deinit(testing.allocator);
    }
};

test "plants stand on every kind of ground, in and on it, clear of each other and the rest" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var woods: test_data.Woods = try .init(test_data.wooded);
    defer woods.deinit();
    var p: Placed = try .of(everywhere_thick, &woods, test_data.NoEdits{});
    defer p.deinit();
    var on: std.EnumArray(Part.Kind, usize) = .initFill(0);
    var seen: [kinds.len]bool = @splat(false);
    for (p.plants.items, 0..) |a, i| {
        const part: Part = .ofCell(chunk, a.cell, a.part);
        const n = part.normal();
        const edges = part.inward(n);
        try testing.expect(part.insideBy(&edges, a.at, -1e-3));
        try testing.expectApproxEqAbs(part.heightAt(n, a.at.x, a.at.z), a.at.y, 1e-3);
        on.getPtr(Part.kind(a.part)).* += 1;
        const kind = kindOf(a.species);
        seen[@backingInt(a.species) - Species.first_young] = true;
        try testing.expect(a.slope <= @tan(std.math.degreesToRadians(kind.steepest)));
        try testing.expect(a.height >= kind.height[0] and a.height <= kind.height[1]);
        try testing.expect(a.cell.distance(.zero) > spawn_clear_rings);
        for (p.plants.items[i + 1 ..]) |b| try testing.expect(a.at.planDistance(b.at) >= everywhere_thick.pool.crowding * (a.reach() + b.reach()));
        for (p.obstacles.items) |b| try testing.expect(a.at.planDistance(b.center) >= b.form.stem_reach + a.reach() / 2);
        for (p.stones.items) |st| try testing.expect(a.at.planDistance(st.center) >= st.form.reach + stem_room);
        for (p.shrooms.items) |sh| if (!sh.isObstacle()) try testing.expect(a.at.planDistance(sh.center) >= sh.reach() + stem_room);
    }
    // Round the trees, within a clump's straying.
    for (p.plants.items) |a| {
        var near = false;
        for (woods.list.items) |t| near = near or t.tree.base.planDistance(a.at) <= t.tree.radius + farthest;
        try testing.expect(near and !woods.grove().meets(a.at, a.reach() / 2, a.at.y + a.height));
    }
    for (on.values) |n| try testing.expect(n >= 10);
    // Most of the ground is gaps, and so are most plants' spots.
    try testing.expect(on.get(.quad) + on.get(.junction) > on.get(.top));
    var n_seen: usize = 0;
    for (seen) |x| n_seen += @intFromBool(x);
    try testing.expect(n_seen >= 6);
}

test "about two plants to a tree, the same each time, and none without trees" {
    var woods: test_data.Woods = try .init(.{});
    defer woods.deinit();
    var a: Placed = try .of(.{}, &woods, test_data.NoEdits{});
    defer a.deinit();
    var b: Placed = try .of(.{}, &woods, test_data.NoEdits{});
    defer b.deinit();
    try testing.expectEqualSlices(Plant, a.plants.items, b.plants.items);
    try testing.expect(a.plants.items.len >= woods.own and a.plants.items.len <= 4 * woods.own);
    woods.list.clearRetainingCapacity();
    var none: Placed = try .of(.{}, &woods, test_data.NoEdits{});
    defer none.deinit();
    try testing.expectEqual(0, none.plants.items.len);
}

test "a dig only takes plants away: those on parts touching the cell" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain: Terrain = .init(testing.allocator, world.chunk_radius, world.hex_size);
    defer terrain.deinit();
    try terrain.insert(chunk);
    var woods: test_data.Woods = try .init(test_data.wooded);
    defer woods.deinit();
    var all: Placed = try .of(everywhere_thick, &woods, test_data.NoEdits{});
    defer all.deinit();
    const dug = all.plants.items[all.plants.items.len / 2].cell;
    var left: Placed = try .of(everywhere_thick, &woods, test_data.OneCell{ .cell = dug });
    defer left.deinit();
    var next: usize = 0;
    for (all.plants.items) |p| {
        if (clearedBy(&terrain, dug, p)) continue;
        try testing.expectEqual(p, left.plants.items[next]);
        next += 1;
    }
    try testing.expectEqual(left.plants.items.len, next);
    try testing.expect(next < all.plants.items.len);
}

test "across a border a plant goes by its tree's biome, whatever ground it stands on" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    // A world with a border over the chunk, so trees and ground of both sides meet.
    const land: Traits.Map = for (0..200) |seed| {
        const biomes: Biomes = .{ .seed = @intCast(seed) };
        var other: usize = 0;
        for (chunk.cells) |c| other += @intFromBool(biomes.at(c.hex()) != biomes.at(.zero));
        if (other > chunk.cells.len / 3) break .{ .biomes = biomes };
    } else return error.NoBorder;
    var woods: test_data.Woods = try .init(test_data.wooded);
    defer woods.deinit();
    const here = land.biomes.at(.zero);
    var s = everywhere_thick;
    s.land = land;
    s.land.table.set(here, .{ .young_trees = .{ .amount = 0 } });
    // The trees of one biome grow all the plants, those of the other none: just
    // as if the others weren't there.
    var all: Placed = try .of(s, &woods, test_data.NoEdits{});
    defer all.deinit();
    var stray: usize = 0;
    for (all.plants.items) |p| stray += @intFromBool(land.biomes.at(p.cell) == here);
    try testing.expect(stray > 0);
    for (woods.list.items) |t| {
        var spots: Spots = .init(&s, t.tree);
        try testing.expectEqual(land.biomes.at(t.tree.cell) == here, spots.next() == null);
    }
}

test "a biome's spread moves plants out from the trunk, within `farthest`" {
    var mean: [3]f32 = @splat(0);
    for ([_]f32{ -5, 0, 13 }, &mean) |spread, *m| {
        var s = everywhere_thick;
        s.pool.clump = 0;
        s.land.table = .initFill(.{ .young_trees = .{ .spread = spread } });
        const tree: Tree = .forTest(3, 4, 1.5);
        var spots: Spots = .init(&s, tree);
        while (spots.next()) |spot| {
            const d = std.math.hypot(spot.xz[0] - tree.base.x, spot.xz[1] - tree.base.z);
            try testing.expect(d >= tree.radius - 1e-4 and d <= farthest + 1e-4);
            m.* += d;
        }
    }
    try testing.expect(mean[0] < mean[1] and mean[1] < mean[2]);
}

test "steep ground takes the plants that hold on, and a cliff none" {
    const s: Settings = .{};
    const steep = @tan(std.math.degreesToRadians(@as(f32, 70)));
    for (0..200) |i| {
        const x: f32 = @floatFromInt(i);
        const at: Vec3 = .{ .x = 11 * x, .y = 5, .z = -7 * x };
        const u = @mod(x * 0.618, 1);
        try testing.expect(kindOf(s.speciesAt(if (i % 2 == 0) .pine else .broadleaf, at, steep, u).?).steepest >= 70);
        try testing.expect(s.speciesAt(if (i % 2 == 0) .pine else .broadleaf, at, 0, u) != null);
        try testing.expectEqual(null, s.speciesAt(if (i % 2 == 0) .pine else .broadleaf, at, 50, u));
    }
}

test "each reaches as far as gen-ffi lets it" {
    var lines = std.mem.tokenizeScalar(u8, test_data.species_table, '\n');
    for (0..Species.first_young) |_| _ = lines.next();
    for (kinds) |k| {
        var fields = std.mem.splitScalar(u8, lines.next().?, '\t');
        _ = fields.next();
        try testing.expectEqual(k.reach, try std.fmt.parseFloat(f32, fields.next().?));
    }
}
