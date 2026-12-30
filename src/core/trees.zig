//! Where trees stand and what each is grown from: in woods with open ground
//! between them, one on a hex top, as tall as the cell drew and its trunk as
//! thick as such a tree's is, within what the top holds.
//! Placed before the stones and shrooms, which keep clear of them (`Grove`).
//!
//! Two of the game's own noises (its own seed) set the odds everywhere: wide
//! woods, and small clumps within them; a few lone trees stand outside. A cell
//! rolls against them, a wide hex top at lower odds than a small one, and draws
//! its species: the higher the ground, the more often a pine. The same species
//! may stand side by side; of two species within `spacing` steps of each other,
//! only the higher rank keeps its tree (`cellsOver`). Its tree is then grown
//! for it alone (`plant`, one seed at a time): the first of `max_seeds` seeds
//! of its own with a turn whose branches and foliage hang `clearance`, times its
//! biome's `TreeGrowth.air`, or more over all ground under them, hillsides beside it included, and none if there
//! is no such. `Forest` grows them one by one and keeps them.
//!
//! Its biome says how it grows (`Traits`): droop, bends and size, drawn per cell.
//! A posed tree that doesn't fit goes back towards the plain one over the later
//! half of its seeds, so odd shapes leave no more cells bare.
//!
//! All of it reads only the seed and the cells as generated (`CellField`), so
//! every chunk works out the same trees round its edge, loaded or not, and a
//! dig, which only lowers ground, changes none of them.

// ---- Tuning: change these to change the trees. ----

/// The world's own numbers, before a biome changes how its trees grow
/// (`Traits.TreeGrowth`, `Traits.TreePose`).
pub const Pool = struct {
    /// Odds that a cell in the thick of a wood rolls a tree.
    wood_odds: f32 = 0.55,
    /// Odds that any cell rolls one, open ground too.
    lone_odds: f32 = 0.004,
    /// Size of the woods and the open ground between them: the noise's scale, m.
    wood_scale: f32 = 220,
    /// Noise levels, mapped to `0..1` (`Fbm.level`): open ground below the first,
    /// the thick of a wood from the second.
    wood_levels: [2]f32 = .{ 0.49, 0.6 },
    /// Size of the clumps in a wood, m, and their noise levels.
    clump_scale: f32 = 25,
    clump_levels: [2]f32 = .{ 0.45, 0.6 },
    /// What is left of `wood_odds` between a wood's clumps.
    between_clumps: f32 = 0.06,
    /// Hex tops up to the first radius, m, take the full odds; from the second on
    /// only `wide_top_odds` of them.
    hex_tops: [2]f32 = .{ 1, 2.6 },
    wide_top_odds: f32 = 0.2,
    /// Odds that a tree is a pine, on ground up to the first height, m, and from
    /// the second on; the others are broadleaves.
    pine_odds: [2]f32 = .{ 0.25, 0.92 },
    pine_heights: [2]f32 = .{ 2, 24 },
    /// Steps kept clear between two trees of different species.
    spacing: u32 = 2,
    /// How tall trees grow, m, before their trunk is fitted to its hex top.
    height_range: [2]f32 = .{ 8, 28 },
    /// How rare tall ones are: 1 makes every height as likely, more favours low.
    height_bias: f32 = 2.5,
    /// Hex top left bare round the trunk at least, as a fraction of the top's
    /// radius, so the cell still shows. A thinner trunk leaves more.
    trunk_margin: f32 = 0.2,
    /// The thinnest trunk, as a share of the thickest its hex top holds.
    min_trunk: f32 = 0.25,
    /// How far out from its trunk a crown may reach, m. The ground known round a
    /// chunk (`CellField`) allows no more.
    max_crown: f32 = 16,
    /// Seeds tried for a cell before it stays bare.
    max_seeds: u32 = 24,

    pub const ranges = .{
        .wood_odds = [2]f32{ 0, 1 },
        .lone_odds = [2]f32{ 0, 0.2 },
        .wood_scale = [2]f32{ 10, 1000 },
        .wood_levels = [2]f32{ 0, 1 },
        .clump_scale = [2]f32{ 5, 200 },
        .clump_levels = [2]f32{ 0, 1 },
        .between_clumps = [2]f32{ 0, 1 },
        .hex_tops = [2]f32{ 0, world.hex_size },
        .wide_top_odds = [2]f32{ 0, 1 },
        .pine_odds = [2]f32{ 0, 1 },
        .pine_heights = [2]f32{ 0, world.max_height },
        .spacing = [2]f32{ 0, 2 },
        .height_range = [2]f32{ 1, 60 },
        .height_bias = [2]f32{ 0.2, 5 },
        .trunk_margin = [2]f32{ 0.1, 0.9 },
        .min_trunk = [2]f32{ 0.05, 1 },
        .max_crown = [2]f32{ 1, 16 },
        .max_seeds = [2]f32{ 1, 48 },
    };
    pub const brief = "Where trees grow and how big: odds per cell in a wood and outside, the woods' and clumps' noise, pines by height, sizes in m";
};

/// Steps round the player's spawn cell with no tree.
pub const spawn_clear_rings: u32 = 1;
/// How much light a tree takes, from the darkest to the lightest one.
pub const shade_range: [2]f32 = .{ 0.88, 1 };

// ---------------------------------------------------

const std = @import("std");
const Brush = @import("Brush.zig");
const CellField = @import("CellField.zig");
const Fbm = @import("Fbm.zig");
const Hex = @import("Hex.zig");
const Params = @import("Params.zig");
const Rng = @import("geom").Rng;
const Traits = @import("Traits.zig");
const Tree = @import("Tree.zig");
const TreeShape = @import("TreeShape.zig");
const Vec3 = @import("geom").Vec3;
const ground = @import("ground.zig");
const world = @import("world.zig");

/// What placement goes by; the defaults are the pool's alone, no biome changing them.
pub const Settings = struct {
    /// Seeds where the woods are, and every random draw.
    seed: u32 = world.tree_seed,
    /// Seeds the clumps in them.
    clump_seed: u32 = world.tree_clump_seed,
    pool: Pool = .{},
    /// How trees grow in each biome; a tree goes by that of its cell.
    land: Traits.Map = .{},
    /// Air under every branch, needle and leaf, m, times the biome's
    /// `TreeGrowth.air`. Below 1 the walker wades through what hangs lower
    /// (`Planted.wade`). The trunk above its first branch gets it times
    /// `TreeGrowth.size` instead.
    clearance: f32 = ground.head_height,

    pub fn of(seeds: world.Seeds, params: *const Params) Settings {
        return .{ .seed = seeds.tree, .clump_seed = seeds.tree_clump, .pool = params.trees, .land = .{ .biomes = .{ .seed = seeds.biome }, .table = params.biomes } };
    }

    /// Where the woods are.
    fn woods(s: *const Settings) Fbm {
        return .{ .seed = s.seed, .scale = s.pool.wood_scale };
    }

    /// Where the clumps in them are.
    fn clumps(s: *const Settings) Fbm {
        return .{ .seed = s.clump_seed, .scale = s.pool.clump_scale, .octaves = 2 };
    }

    /// Whether cell `c` at `x`, `z`, which drew `u` in `0..1`, wants a tree.
    fn wants(s: Settings, c: CellField.Cell, x: f32, z: f32, u: f32) bool {
        // `oddsAt` gives no more than this: often no need to ask the noise.
        return u < s.pool.wood_odds + s.pool.lone_odds and u < s.oddsAt(c, x, z);
    }

    /// The species that grows on cell `c`, which drew `u` in `0..1`.
    fn speciesAt(s: Settings, c: CellField.Cell, u: f32) TreeShape.Species {
        return if (u < ramp(s.pool.pine_heights, s.pool.pine_odds, c.height)) .pine else .broadleaf;
    }

    /// The odds that a cell `c` at `x`, `z` rolls a tree.
    fn oddsAt(s: Settings, c: CellField.Cell, x: f32, z: f32) f32 {
        const wood = ease(s.woods().level(s.pool.wood_levels, x, z));
        // Most ground is open: no need to look for clumps there.
        const clump = if (wood > 0) ease(s.clumps().level(s.pool.clump_levels, x, z)) else 0;
        const top = ramp(s.pool.hex_tops, .{ 1, s.pool.wide_top_odds }, c.radius);
        return top * (s.pool.wood_odds * wood * std.math.lerp(s.pool.between_clumps, 1, clump) + s.pool.lone_odds);
    }

    /// The thickest trunk a hex top of radius `top` holds, its radius in m.
    pub fn maxTrunk(s: Settings, top: f32) f32 {
        return top * (1 - s.pool.trunk_margin);
    }

    /// The trunk's radius, m, on a hex top of radius `top`: the one that makes
    /// the tree `height` tall, within what the top holds.
    /// @param tall {f32} the tree's height in trunk radii.
    fn trunkRadius(s: Settings, top: f32, height: f32, tall: f32) f32 {
        const most = s.maxTrunk(top);
        return std.math.clamp(height / tall, most * s.pool.min_trunk, most);
    }
};

/// Steps past a chunk's own cells whose trees may reach over them: a crown
/// reaches `max_crown` from its trunk, and a hex `hex_size` from its centre.
pub const outer_rings: u32 = 3;
comptime {
    const most = Pool.ranges;
    // Centres `k` steps apart are at least `1.5·k` hex sizes apart.
    std.debug.assert(most.max_crown[1] + world.hex_size < 1.5 * world.hex_size * (outer_rings + 1));
    // `CellField` holds the ground under the outermost trees' crowns, and
    // the cells they compete with.
    const under = (most.max_crown[1] + 2 * world.hex_size) / (1.5 * world.hex_size);
    std.debug.assert(world.chunk_radius + outer_rings + @as(i32, @intFromFloat(@ceil(under))) <= CellField.rings);
    std.debug.assert(world.chunk_radius + outer_rings + most.spacing[1] <= CellField.rings);
    std.debug.assert(TreeShape.trunk_lean * (1 - most.trunk_margin[0]) <= most.trunk_margin[0]);
}

/// From the first of `to` to the second, eased, as `v` goes from the first of
/// `from` to the second.
fn ramp(from: [2]f32, to: [2]f32, v: f32) f32 {
    return std.math.lerp(to[0], to[1], ease(std.math.clamp((v - from[0]) / (from[1] - from[0]), 0, 1)));
}

/// `t` in `0..1`, flat at both ends: no edge shows where trees begin.
fn ease(t: f32) f32 {
    return t * t * (3 - 2 * t);
}

/// A tree and the shape grown for it, which stays the `Forest`'s, or, for a
/// young plant, its `Sprouts`' (with no underside: `TreeShape.read`).
pub const Planted = struct {
    tree: Tree,
    shape: TreeShape,
    /// Its size, m, if it stops showing with distance (`PropMesh.Writer.prop`).
    size: ?f32 = null,
    /// How far from its foot it hangs or stands below head height, m, where the
    /// walker wades through it (`Brush`); 0 if nowhere.
    wade: f32 = 0,
};

/// Appends what the walker wades through of `planted`, seen from above.
pub fn wadeCircles(planted: []const Planted, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Brush.Circle)) error{OutOfMemory}!void {
    for (planted) |p| if (p.wade > 0) try out.append(gpa, .{ .x = p.tree.base.x, .z = p.tree.base.z, .r = p.wade });
}

/// Appends the cells whose trees may reach over the middle chunk of `field`:
/// its own first, then those up to `outer_rings` round it. Whether a tree
/// fits there is for `plant` to find out.
pub fn cellsOver(s: Settings, field: *const CellField, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Hex)) error{OutOfMemory}!void {
    var buf: [Hex.rangeCount(world.chunk_radius + outer_rings)]Hex = undefined;
    for (field.center.spiral(world.chunk_radius + outer_rings, &buf)) |c| {
        if (keeps(s, field, c)) try out.append(gpa, c);
    }
}

/// Whether `cell` wants a tree and outranks those of the other species near it.
fn keeps(s: Settings, field: *const CellField, cell: Hex) bool {
    const own = roll(s, field, cell) orelse return false;
    var buf: [Hex.rangeCount(Pool.ranges.spacing[1])]Hex = undefined;
    for (cell.spiral(s.pool.spacing, &buf)[1..]) |o| {
        const other = roll(s, field, o) orelse continue;
        if (other.species == own.species) continue;
        if (other.rank > own.rank or (other.rank == own.rank and Hex.order(o, cell) == .lt)) return false;
    }
    return true;
}

/// What a cell draws before anything else.
const Draw = struct {
    /// Whether it wants a tree (`Settings.wants`).
    want: f32,
    species: TreeShape.Species,
    /// Its rank among the cells that do.
    rank: u64,

    fn of(s: Settings, cell: Hex, c: CellField.Cell) Draw {
        var rng: Rng = .init(s.seed, cell.key(), 0);
        return .{ .want = rng.unit(), .species = s.speciesAt(c, rng.unit()), .rank = rng.inner.next() };
    }
};

/// The draw of a cell that wants a tree, or null if it wants none.
fn roll(s: Settings, field: *const CellField, cell: Hex) ?Draw {
    const c = field.get(cell) orelse return null;
    if (cell.distance(.zero) <= spawn_clear_rings) return null;
    const draw: Draw = .of(s, cell, c);
    const xz = cell.toWorld(world.hex_size);
    return if (s.wants(c, xz[0], xz[1], draw.want)) draw else null;
}

/// Grows seed number `attempt` of `cell`, one that `cellsOver` gave, and
/// turns it until its branches touch nothing. The cell's tree is the first
/// attempt that fits, of `Pool.max_seeds`.
/// @param grower {anytype} has `fn grow(TreeShape.Species, u32, ?TreeShape.Pose) ?[]const u8`,
///   a seed's tree as `fl_tree` gives it, or null if it has none, and `fn free([]const u8) void`.
/// @returns {?Planted} the caller's, or null if this seed doesn't fit.
pub fn plant(s: Settings, field: *const CellField, cell: Hex, attempt: u32, grower: anytype, gpa: std.mem.Allocator) error{ BadTree, OutOfMemory }!?Planted {
    const c = field.get(cell) orelse return null;
    const xz = cell.toWorld(world.hex_size);
    // What every attempt shares, then a stream for each.
    var rng: Rng = .init(s.seed, cell.key(), 1);
    const shade = rng.range(shade_range);
    const species = Draw.of(s, cell, c).species;
    const height = std.math.lerp(s.pool.height_range[0], s.pool.height_range[1], std.math.pow(f32, rng.unit(), s.pool.height_bias));
    const traits = s.land.at(cell);
    const growth = traits.tree_growth;
    const pose = if (traits.tree_pose) |from| from.draw(&rng, givenUp(s, attempt)) else null;
    rng = .init(s.seed, cell.key(), @intCast(2 + attempt));
    const seed: u32 = @truncate(rng.inner.next());
    const first_turn = rng.index(Tree.turns);

    const bytes = grower.grow(species, seed, pose) orelse return null;
    defer grower.free(bytes);
    const grown: TreeShape = try .read(bytes);
    const radius = growth.size * s.trunkRadius(c.radius, height, grown.height);
    const air: std.EnumArray(TreeShape.Hang, f32) = .init(.{
        .bare = 0, // it may lean, but not dip into the ground
        .leader = growth.size * s.clearance,
        .crown = growth.air * s.clearance,
    });
    var tree: Tree = .{
        .cell = cell,
        .turn = 0,
        .base = .{ .x = xz[0], .y = c.height, .z = xz[1] },
        .radius = radius,
        .shade = shade,
    };
    if (grown.reach * tree.radius > s.pool.max_crown or !mayFit(air.get(.crown), tree, grown.lowest, field)) return null;
    const shape = try grown.keep(gpa);
    for (0..Tree.turns) |k| {
        tree.turn = @intCast((first_turn + k) % Tree.turns);
        for (shape.under.values, air.values) |bins, clearance| {
            if (!clears(tree, bins, field, clearance)) break;
        } else {
            tree.trunk = shape.sections();
            return .{ .tree = tree, .shape = shape, .wade = wadeReach(tree, shape.under.get(.crown), field, s.clearance) };
        }
    }
    shape.deinit(gpa);
    return null;
}

/// How far seed number `attempt` goes back to the plain tree, `0..1`: not at all
/// for the first half of `max_seeds`.
fn givenUp(s: Settings, attempt: u32) f32 {
    const share = @as(f32, @floatFromInt(attempt)) / @as(f32, @floatFromInt(@max(s.pool.max_seeds, 2) - 1));
    return @max(0, 2 * share - 1);
}

/// Whether the corner of `tree` that hangs lowest clears the ground at any
/// turn: nearly every misfit fails here, before its underside is worked out.
fn mayFit(clearance: f32, tree: Tree, lowest: Vec3, field: *const CellField) bool {
    var t = tree;
    for (0..Tree.turns) |k| {
        t.turn = @intCast(k);
        const p = t.toWorld(lowest);
        // A hair looser than `clears`, whose bins round down.
        if (p.y >= field.ceiling(p.x, p.z, 0) + clearance - 1e-3) return true;
    }
    return false;
}

/// Whether `bins` of `tree`'s underside hang `clearance` over the ground.
fn clears(tree: Tree, bins: []const TreeShape.Bin, field: *const CellField, clearance: f32) bool {
    for (bins) |b| {
        const p = tree.toWorld(b);
        // Lowest first: past the highest cell, the rest clear too.
        if (p.y >= field.highest + clearance) return true;
        if (p.y < field.ceiling(p.x, p.z, TreeShape.bin_reach * tree.radius) + clearance) return false;
    }
    return true;
}

/// How far from `tree`'s trunk one of `bins` hangs less than `head` over the
/// ground, m, or 0.
fn wadeReach(tree: Tree, bins: []const TreeShape.Bin, field: *const CellField, head: f32) f32 {
    const pad = TreeShape.bin_reach * tree.radius;
    var far: f32 = 0;
    for (bins) |b| {
        const p = tree.toWorld(b);
        if (p.y >= field.highest + head) break; // lowest first
        const out = p.planDistance(tree.base) + pad;
        if (out > far and p.y < field.ceiling(p.x, p.z, pad) + head) far = out;
    }
    return far;
}

/// The trees over a chunk, for what is placed after them.
pub const Grove = struct {
    trees: []const Planted,

    /// No trees.
    pub const none: Grove = .{ .trees = &.{} };

    /// Whether something at `p` reaching `reach` meets a trunk's foot.
    pub fn atTrunk(g: Grove, p: Vec3, reach: f32) bool {
        for (g.trees) |t| if (t.tree.base.planDistance(p) < t.tree.radius + reach) return true;
        return false;
    }

    /// Whether something upright at `p`, reaching `reach` and topping out at
    /// `top` (world y), meets a trunk, a branch or foliage.
    pub fn meets(g: Grove, p: Vec3, reach: f32, top: f32) bool {
        if (g.atTrunk(p, reach)) return true;
        for (g.trees) |planted| {
            const t = planted.tree;
            const shape = planted.shape;
            if (t.base.planDistance(p) > shape.reach * t.radius + reach) continue;
            for (shape.under.values) |bins| for (bins) |b| {
                const w = t.toWorld(b);
                if (w.y >= top) break; // lowest first
                if (w.planDistance(p) < reach + TreeShape.bin_reach * t.radius) return true;
            };
        }
        return false;
    }
};

const testing = std.testing;
const Chunk = @import("Chunk.zig");
const Biome = @import("Biomes.zig").Biome;
const Terrain = @import("Terrain.zig");
const test_data = @import("test_data.zig");

fn plain(_: Hex) CellField.Cell {
    return .{ .height = 5, .radius = 1.3 };
}
fn slope(h: Hex) CellField.Cell {
    return .{ .height = 15 + 1.5 * @as(f32, @floatFromInt(h.q)), .radius = 1.3 };
}
fn pit(h: Hex) CellField.Cell {
    return .{ .height = if (h.eql(.{ .q = 3, .r = 0 })) 0 else 36, .radius = 1.3 };
}

/// Every vertex and tri middle of `p` but its bare trunk's.
fn expectClear(field: *const CellField, planted: Planted, clearance: f32) !void {
    const shape = planted.shape;
    for (0..shape.near.tris.len + shape.cards.len) |i| {
        // Wood, then foliage standing on edge, as low as it hangs.
        const c = if (i < shape.near.tris.len) shape.near.corners(shape.near.tris[i]) else edge: {
            const card = shape.cards[i - shape.near.tris.len];
            const line = card.tip.sub(card.base).normalize();
            const down = line.scale(line.y).sub(.up).normalize().scale(card.width / 2);
            break :edge .{ card.base, card.tip, card.base.lerp(card.tip, card.widest()).add(down) };
        };
        const mid = c[0].add(c[1]).add(c[2]).scale(1.0 / 3.0);
        for (c ++ [_]Vec3{mid}) |p| {
            if (i < shape.n_trunk and p.y <= shape.trunk_height) continue;
            const w = planted.tree.toWorld(p);
            try testing.expect(w.y >= field.ceiling(w.x, w.z, 0) + clearance - 1e-3);
        }
    }
}

/// The tree of `cell`, all its attempts at once.
fn plantAny(s: Settings, field: *const CellField, cell: Hex) !?Planted {
    for (0..s.pool.max_seeds) |i| {
        if (try plant(s, field, cell, @intCast(i), test_data.Grower{}, testing.allocator)) |p| return p;
    }
    return null;
}

test "plant: plain ground and steep slopes get trees that touch nothing, a pit none" {
    const s: Settings = .{};
    const cell: Hex = .{ .q = 3, .r = 0 };
    inline for (.{ plain, slope }) |cellAt| {
        const f = test_data.field(.zero, cellAt);
        const p = try plantAny(s, &f, cell) orelse return error.NoTree;
        defer p.shape.deinit(testing.allocator);
        try testing.expect(p.tree.radius <= s.maxTrunk(1.3) and p.tree.radius >= s.pool.min_trunk * s.maxTrunk(1.3));
        try testing.expect(p.shape.reach * p.tree.radius <= s.pool.max_crown);
        try expectClear(&f, p, s.clearance);
    }
    try testing.expectEqual(null, try plantAny(s, &test_data.field(.zero, pit), cell));
}

test "a trunk is as thick as its tree's height asks, within its hex top" {
    const s: Settings = .{ .pool = .{ .trunk_margin = 0.2, .min_trunk = 0.35 } };
    try testing.expectApproxEqAbs(0.5, s.trunkRadius(1.25, 15, 30), 1e-6);
    try testing.expectApproxEqAbs(1, s.trunkRadius(1.25, 60, 30), 1e-6);
    try testing.expectApproxEqAbs(0.35, s.trunkRadius(1.25, 6, 30), 1e-6);
}

/// `plain` ground, but every tree grows as biome `b`'s.
fn allAs(b: Biome) Settings {
    return .{ .land = .{ .table = .initFill(Traits.biomes.get(b)) } };
}

test "a yellow tree is a third of the cyan one its cell would grow" {
    const f = test_data.field(.zero, plain);
    const cell: Hex = .{ .q = 3, .r = 0 };
    const cyan = try plant(allAs(.cyan), &f, cell, 0, test_data.Grower{}, testing.allocator) orelse return error.NoTree;
    defer cyan.shape.deinit(testing.allocator);
    const yellow = try plant(allAs(.yellow), &f, cell, 0, test_data.Grower{}, testing.allocator) orelse return error.NoTree;
    defer yellow.shape.deinit(testing.allocator);
    try testing.expectApproxEqAbs(0.33 * cyan.tree.radius, yellow.tree.radius, 1e-5);
    try testing.expectEqual(0, cyan.wade);
    // Its first branch leaves below the eye: the trunk past it stops the aim too.
    const foot = yellow.tree.base;
    const eye: Vec3 = .{ .x = foot.x - 4, .y = foot.y + ground.eye_height, .z = foot.z };
    try testing.expect(yellow.shape.trunk_height * yellow.tree.radius < ground.eye_height);
    try testing.expect(yellow.tree.hitAlong(eye, .{ .x = 1, .y = 0, .z = 0 }) != null);
    try testing.expect(yellow.wade > 0 and yellow.wade <= (yellow.shape.reach + 2 * TreeShape.bin_size) * yellow.tree.radius);
    var circles: std.ArrayListUnmanaged(Brush.Circle) = .empty;
    defer circles.deinit(testing.allocator);
    try wadeCircles(&.{ cyan, yellow }, testing.allocator, &circles);
    try testing.expectEqual(1, circles.items.len);
    try testing.expectEqual(yellow.wade, circles.items[0].r);
}

test "a cell's pose is its own, the same for each early seed, and gives way to the plain one" {
    const Watch = struct {
        seen: *?TreeShape.Pose,
        pub fn grow(w: @This(), _: TreeShape.Species, _: u32, pose: ?TreeShape.Pose) ?[]const u8 {
            w.seen.* = pose;
            return null;
        }
        pub fn free(_: @This(), _: []const u8) void {}
    };
    const f = test_data.field(.zero, plain);
    const s = allAs(.purple);
    var seen: [4]?TreeShape.Pose = undefined;
    for (&seen, [_]Hex{ .{ .q = 3, .r = 0 }, .{ .q = 3, .r = 0 }, .{ .q = 4, .r = 0 }, .{ .q = 3, .r = 0 } }, [_]u32{ 0, 1, 0, s.pool.max_seeds - 1 }) |*p, cell, attempt| {
        _ = try plant(s, &f, cell, attempt, Watch{ .seen = p }, testing.allocator);
    }
    try testing.expectEqual(seen[0], seen[1]);
    try testing.expect(seen[0].?.bend != 0 and seen[0].?.bend != seen[2].?.bend);
    try testing.expectEqual(null, seen[3]);
}

test "plant: no crown past the limit" {
    const f = test_data.field(.zero, plain);
    try testing.expectEqual(null, try plantAny(.{ .pool = .{ .max_crown = 1 } }, &f, .{ .q = 3, .r = 0 }));
}

test "a slope turns some trees away: the fit is what keeps them clear" {
    const f = test_data.field(.zero, slope);
    var turned_away: usize = 0;
    var fitting: usize = 0;
    for (test_data.trees) |bytes| {
        const shape: TreeShape = try .parse(testing.allocator, bytes);
        defer shape.deinit(testing.allocator);
        const xz = (Hex{ .q = 3, .r = 0 }).toWorld(world.hex_size);
        var t: Tree = .forTest(xz[0], xz[1], 10 / shape.height); // low ones
        t.base.y = slope(.{ .q = 3, .r = 0 }).height;
        for (0..Tree.turns) |k| {
            t.turn = @intCast(k);
            const fits = clears(t, shape.under.get(.crown), &f, ground.head_height);
            if (fits) fitting += 1 else turned_away += 1;
            if (fits) try testing.expect(mayFit(ground.head_height, t, shape.lowest, &f));
        }
    }
    try testing.expect(turned_away > 0 and fitting > 0);
}

/// The cells of `cellsOver`, the caller's.
fn cellsOf(s: Settings, field: *const CellField) ![]const Hex {
    var cells: std.ArrayListUnmanaged(Hex) = .empty;
    errdefer cells.deinit(testing.allocator);
    try cellsOver(s, field, testing.allocator, &cells);
    return cells.toOwnedSlice(testing.allocator);
}

/// Woods everywhere, every cell in the thick of one.
const all_wood: Settings = .{ .pool = .{ .wood_levels = test_data.everywhere, .clump_levels = test_data.everywhere } };

test "one species stands side by side, two keep their distance" {
    const cells = try cellsOf(all_wood, &test_data.field(.zero, plain));
    defer testing.allocator.free(cells);
    var side_by_side: usize = 0;
    for (cells, 0..) |a, i| for (cells[i + 1 ..]) |b| {
        const same = Draw.of(all_wood, a, plain(a)).species == Draw.of(all_wood, b, plain(b)).species;
        if (!same) try testing.expect(a.distance(b) > all_wood.pool.spacing);
        side_by_side += @intFromBool(a.distance(b) == 1);
    };
    try testing.expect(side_by_side > 0);
}

test "pines take over with height" {
    var pines: [2]usize = @splat(0);
    var buf: [Hex.rangeCount(9)]Hex = undefined;
    for (Hex.zero.spiral(9, &buf)) |c| for ((Pool{}).pine_heights, &pines) |y, *n| {
        n.* += @intFromBool(Draw.of(.{}, c, .{ .height = y, .radius = 1 }).species == .pine);
    };
    try testing.expect(pines[1] > 2 * pines[0] and pines[0] > 0 and pines[1] < buf.len);
}

test "wide hex tops and open ground take few of the odds" {
    var open = all_wood;
    open.pool.wood_levels = .{ 1.5, 2 };
    const pool: Pool = .{};
    const full = pool.wood_odds + pool.lone_odds;
    const small: CellField.Cell = .{ .height = 5, .radius = pool.hex_tops[0] };
    const wide: CellField.Cell = .{ .height = 5, .radius = pool.hex_tops[1] };
    try testing.expectApproxEqAbs(full, all_wood.oddsAt(small, 0, 0), 1e-6);
    try testing.expectApproxEqAbs(full * pool.wide_top_odds, all_wood.oddsAt(wide, 0, 0), 1e-6);
    try testing.expectApproxEqAbs(pool.lone_odds, open.oddsAt(small, 0, 0), 1e-6);
}

test "the fixture's trees: clear of the real ground, off the spawn cell" {
    const field: CellField = try .init(.zero, test_data.cells_round_bytes);
    const s: Settings = .of(.{}, &.{});
    const cells = try cellsOf(s, &field);
    defer testing.allocator.free(cells);
    var terrain: Terrain = .init(testing.allocator, world.chunk_radius, world.hex_size);
    defer terrain.deinit();
    try terrain.insert(try Chunk.parse(test_data.chunk_bytes));
    var own: usize = 0;
    var n_planted: usize = 0;
    for (cells, 0..) |cell, i| {
        // Its own come first.
        if (cell.toLowerRes(world.chunk_radius).eql(.zero)) own += 1 else try testing.expect(i >= own);
        try testing.expect(cell.distance(.zero) > spawn_clear_rings);
        const p = try plantAny(s, &field, cell) orelse continue;
        defer p.shape.deinit(testing.allocator);
        n_planted += 1;
        const growth = s.land.at(cell).tree_growth;
        try testing.expect(p.tree.radius <= growth.size * s.maxTrunk(field.get(cell).?.radius));
        if (growth.air == 1) try testing.expectEqual(0, p.wade);
        try expectClear(&field, p, growth.air * s.clearance);
        // Against the drawn tris too, the trunk included.
        for (p.shape.near.vertices) |v| {
            const w = p.tree.toWorld(v);
            if (terrain.heightAt(w.x, w.z)) |y| try testing.expect(w.y >= y - 1e-3);
        }
    }
    try testing.expect(own >= 2 and own <= 12);
    try testing.expect(n_planted * 2 > cells.len);
}

test "a grove: its trunks and what hangs low are in the way" {
    const shape: TreeShape = try .parse(testing.allocator, test_data.trees[0]);
    defer shape.deinit(testing.allocator);
    const g: Grove = .{ .trees = &.{.{ .tree = .forTest(0, 0, 1), .shape = shape }} };
    try testing.expect(g.atTrunk(.{ .x = 1.2, .y = 0, .z = 0 }, 0.3));
    try testing.expect(!g.atTrunk(.{ .x = 1.4, .y = 0, .z = 0 }, 0.3));
    var low = shape.under.get(.crown)[0];
    for (shape.under.values) |bins| {
        if (bins.len > 0 and bins[0].y < low.y) low = bins[0];
    }
    const under: Vec3 = .{ .x = low.x, .y = 0, .z = low.z };
    if (std.math.hypot(low.x, low.z) > 1.2) try testing.expect(!g.meets(under, 0.1, low.y - 0.01));
    try testing.expect(g.meets(under, 0.1, low.y + 0.01));
    try testing.expect(!g.meets(.{ .x = 30, .y = 0, .z = 0 }, 5, 100));
    try testing.expect(!Grove.none.meets(.zero, 5, 100));
}
