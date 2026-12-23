//! Where trees stand: in groves over the terrain, one on a hex top, its
//! trunk filling the top but for a margin. Placed before the stones and
//! shrooms, which keep clear of them (`Grove`).
//!
//! The game's own noise (its own seed) gives a `level` in `0..1` everywhere.
//! A cell with a small enough top rolls against `odds` × the level; of the
//! cells that made it within `spacing` steps of each other, only the one that
//! drew the highest rank keeps its tree. It then takes, in an order of its
//! own, the first of the library's shapes and turns whose branches and
//! foliage hang `clearance` or more over all ground under them, hillsides
//! beside it included, and none if there is no such.
//!
//! All of it reads only the seed and the cells as generated (`CellField`), so
//! every chunk works out the same trees round its edge, loaded or not, and a
//! dig, which only lowers ground, changes none of them.

// ---- Tuning: change these to change the trees. ----

/// Hex top left bare round the trunk, as a fraction of the top's radius, so
/// the cell still shows. Wider: thinner trunks, and smaller trees with them.
pub const trunk_margin: f32 = 0.2;
/// Largest hex top that grows a tree, m: a tree is 6 to 11 trunk radii tall,
/// so wider ones would grow giants.
pub const max_hex_top: f32 = 1.6;
/// Odds that a cell inside a grove rolls a tree.
pub const grove_odds: f32 = 0.7;
/// Size of the groves and the gaps between them: the noise's scale, m.
pub const grove_scale: f32 = 60;
/// Noise levels, mapped to `0..1` (`Fbm.level`): no trees below the first,
/// the full odds from the second.
pub const grove_levels: [2]f32 = .{ 0.42, 0.6 };
/// Steps kept clear between two trees.
pub const tree_spacing: u32 = 2;
/// Steps round the player's spawn cell with no tree.
pub const spawn_clear_rings: u32 = 1;
/// How much light a tree takes, from the darkest to the lightest one.
pub const shade_range: [2]f32 = .{ 0.88, 1 };

// ---------------------------------------------------

const std = @import("std");
const CellField = @import("CellField.zig");
const Fbm = @import("Fbm.zig");
const Hex = @import("Hex.zig");
const Rng = @import("Rng.zig");
const Tree = @import("Tree.zig");
const TreeLibrary = @import("TreeLibrary.zig");
const Vec3 = @import("vec.zig").Vec3;
const ground = @import("ground.zig");
const world = @import("world.zig");

/// What placement goes by; the defaults are the tuning constants at the top.
pub const Settings = struct {
    /// Seeds every random draw.
    seed: u32 = world.tree_seed,
    /// Where the groves are.
    noise: Fbm = .{ .seed = world.tree_seed, .scale = grove_scale },
    levels: [2]f32 = grove_levels,
    odds: f32 = grove_odds,
    max_top: f32 = max_hex_top,
    margin: f32 = trunk_margin,
    /// Two trees are at least one step more than this apart.
    spacing: u32 = tree_spacing,
    /// Air under every branch, needle and leaf, m: nobody walks into one.
    clearance: f32 = ground.head_height,
    /// Air between a leaning trunk and the ground beside its hex, m.
    trunk_clearance: f32 = 0.05,
    spawn_rings: u32 = spawn_clear_rings,
    shade: [2]f32 = shade_range,

    /// The trunk's radius on a hex top of radius `top`, m.
    pub fn trunkRadius(s: Settings, top: f32) f32 {
        return top * (1 - s.margin);
    }
};

/// Steps past a chunk's own cells whose trees may reach over them: a crown
/// reaches `max_reach` from its trunk, and a hex `hex_size` from its centre.
pub const outer_rings: u32 = 2;
comptime {
    const s: Settings = .{};
    const crown = TreeLibrary.max_reach * s.trunkRadius(s.max_top);
    // Centres `k` steps apart are at least `1.5·k` hex sizes apart.
    std.debug.assert(crown + world.hex_size < 1.5 * world.hex_size * (outer_rings + 1));
    // `CellField` holds the ground under the outermost trees' crowns, and
    // the cells they compete with.
    const under = (crown + 2 * world.hex_size) / (1.5 * world.hex_size);
    std.debug.assert(world.chunk_radius + outer_rings + @as(i32, @intFromFloat(@ceil(under))) <= CellField.rings);
    std.debug.assert(world.chunk_radius + outer_rings + s.spacing <= CellField.rings);
    std.debug.assert(TreeLibrary.trunk_lean * s.trunkRadius(1) <= s.margin);
}

/// Appends the trees that reach over the middle chunk of `field`: its own
/// first, then those up to `outer_rings` round it.
/// @returns {usize} how many are its own.
pub fn forChunk(s: Settings, library: *const TreeLibrary, field: *const CellField, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Tree)) error{OutOfMemory}!usize {
    var buf: [Hex.rangeCount(world.chunk_radius + outer_rings)]Hex = undefined;
    const cells = field.center.spiral(world.chunk_radius + outer_rings, &buf);
    const n_own = Hex.rangeCount(world.chunk_radius);
    const before = out.items.len;
    for (cells[0..n_own]) |c| if (at(s, library, field, c)) |t| try out.append(gpa, t);
    const own = out.items.len - before;
    for (cells[n_own..]) |c| if (at(s, library, field, c)) |t| try out.append(gpa, t);
    return own;
}

/// The tree on `cell`, if it grows one.
fn at(s: Settings, library: *const TreeLibrary, field: *const CellField, cell: Hex) ?Tree {
    const rank = roll(s, field, cell) orelse return null;
    var buf: [Hex.rangeCount(16)]Hex = undefined;
    for (cell.spiral(s.spacing, &buf)[1..]) |o| {
        const other = roll(s, field, o) orelse continue;
        if (other > rank or (other == rank and Hex.order(o, cell) == .lt)) return null;
    }
    return fit(s, library, field, cell);
}

/// A cell's rank among those that want a tree, or null if it wants none.
fn roll(s: Settings, field: *const CellField, cell: Hex) ?u64 {
    const c = field.get(cell) orelse return null;
    if (c.radius > s.max_top or cell.distance(.zero) <= s.spawn_rings) return null;
    const xz = cell.toWorld(world.hex_size);
    var rng: Rng = .init(s.seed, cell, 0);
    const u = rng.unit();
    // Most often the draw alone decides, without the noise.
    if (u >= s.odds or u >= s.odds * s.noise.level(s.levels, xz[0], xz[1])) return null;
    return rng.inner.next();
}

/// A tree on `cell` whose branches touch nothing: the first that fits, of
/// all shapes and turns in the cell's own order.
fn fit(s: Settings, library: *const TreeLibrary, field: *const CellField, cell: Hex) ?Tree {
    const c = field.get(cell) orelse return null;
    const xz = cell.toWorld(world.hex_size);
    var rng: Rng = .init(s.seed, cell, 1);
    var tree: Tree = .{
        .cell = cell,
        .shape = 0,
        .turn = 0,
        .base = .{ .x = xz[0], .y = c.height, .z = xz[1] },
        .radius = s.trunkRadius(c.radius),
        .trunk_height = 0,
        .shade = rng.range(s.shade),
    };
    var order: [std.math.maxInt(u8) * Tree.turns]u16 = undefined;
    const choices = order[0 .. library.shapes.len * Tree.turns];
    for (choices, 0..) |*o, i| o.* = @intCast(i);
    for (0..choices.len) |i| {
        std.mem.swap(u16, &choices[i], &choices[i + rng.index(choices.len - i)]);
        tree.shape = @intCast(choices[i] / Tree.turns);
        tree.turn = @intCast(choices[i] % Tree.turns);
        const shape = library.of(tree);
        if (!clears(tree, shape.crown, field, s.clearance) or !clears(tree, shape.lean, field, s.trunk_clearance)) continue;
        tree.trunk_height = shape.trunk_height * tree.radius;
        return tree;
    }
    return null;
}

/// Whether `bins` of `tree`'s underside hang `clearance` over the ground.
fn clears(tree: Tree, bins: []const TreeLibrary.Bin, field: *const CellField, clearance: f32) bool {
    for (bins) |b| {
        const p = tree.toWorld(.{ .x = b.x, .y = b.y, .z = b.z });
        // Lowest first: past the highest cell, the rest clear too.
        if (p.y >= field.highest + clearance) return true;
        if (p.y < field.ceiling(p.x, p.z, TreeLibrary.bin_reach * tree.radius) + clearance) return false;
    }
    return true;
}

/// The trees over a chunk, for what is placed after them.
pub const Grove = struct {
    library: *const TreeLibrary,
    trees: []const Tree,

    /// No trees.
    pub const none: Grove = .{ .library = undefined, .trees = &.{} };

    /// Whether something at `p` reaching `reach` meets a trunk's foot.
    pub fn atTrunk(g: Grove, p: Vec3, reach: f32) bool {
        for (g.trees) |t| if (t.base.planDistance(p) < t.radius + reach) return true;
        return false;
    }

    /// Whether something upright at `p`, reaching `reach` and topping out at
    /// `top` (world y), meets a trunk, a branch or foliage.
    pub fn meets(g: Grove, p: Vec3, reach: f32, top: f32) bool {
        if (g.atTrunk(p, reach)) return true;
        for (g.trees) |t| {
            const shape = g.library.of(t);
            if (t.base.planDistance(p) > shape.reach * t.radius + reach) continue;
            for ([_][]const TreeLibrary.Bin{ shape.crown, shape.lean }) |bins| for (bins) |b| {
                const w = t.toWorld(.{ .x = b.x, .y = b.y, .z = b.z });
                if (w.y >= top) break; // lowest first
                if (w.planDistance(p) < reach + TreeLibrary.bin_reach * t.radius) return true;
            };
        }
        return false;
    }
};

const testing = std.testing;
const Chunk = @import("Chunk.zig");
const Terrain = @import("Terrain.zig");
const test_data = @import("test_data.zig");

/// The field round chunk `coord`, `height(cell)` high, every top `radius`.
fn testField(coord: Hex, height: fn (Hex) f32, radius: f32) CellField {
    var buf: [Hex.rangeCount(CellField.rings)]Hex = undefined;
    var cells: [buf.len]Chunk.Cell = undefined;
    for (coord.toHigherRes(world.chunk_radius).spiral(CellField.rings, &buf), &cells) |h, *c| {
        c.* = .{ .q = h.q, .r = h.r, .height = height(h), .radius = radius };
    }
    return CellField.init(coord, std.mem.sliceAsBytes(&cells)) catch unreachable;
}

fn plain(_: Hex) f32 {
    return 5;
}
fn slope(h: Hex) f32 {
    return 15 + 1.5 * @as(f32, @floatFromInt(h.q));
}
fn pit(h: Hex) f32 {
    return if (h.eql(.{ .q = 3, .r = 0 })) 0 else 36;
}

/// Every vertex and tri middle of `t` but its trunk's up to the first fork.
fn expectClear(library: *const TreeLibrary, field: *const CellField, t: Tree, clearance: f32) !void {
    const shape = library.of(t);
    for (shape.tris, 0..) |tri, i| {
        const c = shape.corners(tri);
        const mid = c[0].add(c[1]).add(c[2]).scale(1.0 / 3.0);
        for (c ++ [_]Vec3{mid}) |p| {
            if (i < shape.n_trunk and p.y <= shape.trunk_height) continue;
            const w = t.toWorld(p);
            try testing.expect(w.y >= field.ceiling(w.x, w.z, 0) + clearance - 1e-3);
        }
    }
}

test "fit: plain ground and steep slopes get trees that touch nothing, a pit none" {
    const library = try TreeLibrary.parse(testing.allocator, test_data.tree_bytes);
    defer library.deinit();
    const s: Settings = .{};
    const cell: Hex = .{ .q = 3, .r = 0 };
    inline for (.{ plain, slope }) |height| {
        const f = testField(.zero, height, 1.3);
        const t = fit(s, &library, &f, cell) orelse return error.NoTree;
        try testing.expectApproxEqAbs(1.3 * (1 - s.margin), t.radius, 1e-5);
        try expectClear(&library, &f, t, s.clearance);
    }
    try testing.expectEqual(null, fit(s, &library, &testField(.zero, pit, 1.3), cell));
}

test "a slope turns some trees away: the fit is what keeps them clear" {
    const library = try TreeLibrary.parse(testing.allocator, test_data.tree_bytes);
    defer library.deinit();
    const f = testField(.zero, slope, 1.3);
    var t = fit(.{}, &library, &f, .{ .q = 3, .r = 0 }).?;
    var turned_away: usize = 0;
    var fits: usize = 0;
    for (0..library.shapes.len) |i| for (0..Tree.turns) |k| {
        t.shape = @intCast(i);
        t.turn = @intCast(k);
        if (clears(t, library.of(t).crown, &f, ground.head_height)) fits += 1 else turned_away += 1;
    };
    try testing.expect(turned_away > 0 and fits > 0);
}

test "the fixture's trees: clear of the real ground, apart, off the spawn cell, on small tops" {
    const library = try TreeLibrary.parse(testing.allocator, test_data.tree_bytes);
    defer library.deinit();
    const field: CellField = try .init(.zero, test_data.cells_round_bytes);
    const s: Settings = .{};
    var list: std.ArrayListUnmanaged(Tree) = .empty;
    defer list.deinit(testing.allocator);
    const own = try forChunk(s, &library, &field, testing.allocator, &list);
    var terrain: Terrain = .init(testing.allocator, world.chunk_radius, world.hex_size);
    defer terrain.deinit();
    try terrain.insert(try Chunk.parse(test_data.chunk_bytes));
    for (list.items, 0..) |t, i| {
        try testing.expectEqual(i < own, t.cell.toLowerRes(world.chunk_radius).eql(.zero));
        try testing.expect(t.cell.distance(.zero) > s.spawn_rings);
        try testing.expect(t.radius <= s.trunkRadius(s.max_top));
        for (list.items[i + 1 ..]) |o| try testing.expect(t.cell.distance(o.cell) > s.spacing);
        try expectClear(&library, &field, t, s.clearance);
        // Against the drawn tris too, the trunk included.
        const shape = library.of(t);
        for (shape.vertices) |v| {
            const w = t.toWorld(.{ .x = v[0], .y = v[1], .z = v[2] });
            if (terrain.heightAt(w.x, w.z)) |y| try testing.expect(w.y >= y - 1e-3);
        }
    }
    try testing.expect(own >= 2 and own <= 12);
}

test "neighbouring chunks work out the same trees where they overlap" {
    const library = try TreeLibrary.parse(testing.allocator, test_data.tree_bytes);
    defer library.deinit();
    // The same generated cells seen from two chunks' fields: a slope, whose
    // cells are known everywhere.
    const s: Settings = .{ .levels = .{ 0, 0.01 }, .odds = 0.3 };
    const a = testField(.zero, slope, 1.3);
    const b = testField(.{ .q = 1, .r = 0 }, slope, 1.3);
    var lists: [2]std.ArrayListUnmanaged(Tree) = @splat(.empty);
    defer for (&lists) |*l| l.deinit(testing.allocator);
    _ = try forChunk(s, &library, &a, testing.allocator, &lists[0]);
    _ = try forChunk(s, &library, &b, testing.allocator, &lists[1]);
    var shared: usize = 0;
    for (lists[0].items) |t| {
        if (t.cell.distance(b.center) > world.chunk_radius + outer_rings) continue;
        shared += 1;
        const same = for (lists[1].items) |o| {
            if (o.cell.eql(t.cell)) break o;
        } else return error.Missing;
        try testing.expectEqual(t, same);
    }
    try testing.expect(shared > 0);
}

test "a grove: its trunks and what hangs low are in the way" {
    const library = try TreeLibrary.parse(testing.allocator, test_data.tree_bytes);
    defer library.deinit();
    const t: Tree = .forTest(0, 0, 1);
    const g: Grove = .{ .library = &library, .trees = &.{t} };
    try testing.expect(g.atTrunk(.{ .x = 1.2, .y = 0, .z = 0 }, 0.3));
    try testing.expect(!g.atTrunk(.{ .x = 1.4, .y = 0, .z = 0 }, 0.3));
    const low = library.shapes[0].crown[0];
    const under: Vec3 = .{ .x = low.x, .y = 0, .z = low.z };
    if (std.math.hypot(low.x, low.z) > 1.2) try testing.expect(!g.meets(under, 0.1, low.y - 0.01));
    try testing.expect(g.meets(under, 0.1, low.y + 0.01));
    try testing.expect(!g.meets(.{ .x = 30, .y = 0, .z = 0 }, 5, 100));
    try testing.expect(!Grove.none.meets(.zero, 5, 100));
}
