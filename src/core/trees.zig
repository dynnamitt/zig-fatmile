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

pub const Settings = struct {
    /// Seeds every random draw.
    seed: u32 = world.tree_seed,
    /// Where the groves are.
    noise: Fbm = .{ .seed = world.tree_seed, .scale = 60 },
    /// Noise levels, mapped to `0..1` (`Fbm.level`): no trees below the first.
    levels: [2]f32 = .{ 0.42, 0.6 },
    /// Odds that a cell inside a grove rolls a tree.
    odds: f32 = 0.7,
    /// Largest hex top that grows a tree, m: a tree is 6 to 11 trunk
    /// radii tall, so wider ones would grow giants.
    max_top: f32 = 1.6,
    /// Hex top left bare round the trunk, m, so the cell still shows.
    margin: f32 = 0.15,
    /// Steps between two trees, at least one more than this.
    spacing: u32 = 2,
    /// Air under every branch, needle and leaf, m: nobody walks into one.
    clearance: f32 = ground.head_height,
    /// Air between a leaning trunk and the ground beside its hex, m.
    trunk_clearance: f32 = 0.05,
    /// Steps round the player's spawn cell with no tree.
    spawn_rings: u32 = 1,
    /// How much light a tree takes, as a fraction.
    shade: [2]f32 = .{ 0.88, 1 },
};

/// Steps past a chunk's own cells whose trees may reach over them: a crown
/// reaches `max_reach` from its trunk, and a hex `hex_size` from its centre.
pub const outer_rings: u32 = 2;
/// The longest crown the library may hold, in trunk radii (flora.rs's `MAX_REACH`).
pub const max_reach: f32 = 6.5;

comptime {
    const s: Settings = .{};
    const crown = max_reach * (s.max_top - s.margin);
    // Centres `k` steps apart are at least `1.5·k` hex sizes apart.
    std.debug.assert(crown + world.hex_size < 1.5 * world.hex_size * (outer_rings + 1));
    // `CellField` holds the ground under the outermost trees' crowns, and
    // the cells they compete with.
    const under = (crown + 2 * world.hex_size) / (1.5 * world.hex_size);
    std.debug.assert(world.chunk_radius + outer_rings + @as(i32, @intFromFloat(@ceil(under))) <= CellField.rings);
    std.debug.assert(world.chunk_radius + outer_rings + s.spacing <= CellField.rings);
    std.debug.assert(TreeLibrary.trunk_lean * (s.max_top - s.margin) <= s.margin);
}

/// Appends the trees that reach over chunk `coord`: its own (`isOwn`) and
/// those up to `outer_rings` round it.
/// @param field {*const CellField} the cells round `coord`.
pub fn forChunk(s: Settings, library: *const TreeLibrary, field: *const CellField, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Tree)) error{OutOfMemory}!void {
    var buf: [Hex.rangeCount(world.chunk_radius + outer_rings)]Hex = undefined;
    for (field.center.spiral(world.chunk_radius + outer_rings, &buf)) |cell| {
        if (at(s, library, field, cell)) |t| try out.append(gpa, t);
    }
}

/// Whether tree `t` stands on a cell of chunk `coord`.
pub fn isOwn(t: Tree, coord: Hex) bool {
    return t.cell.toLowerRes(world.chunk_radius).eql(coord);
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
    if (c.radius > s.max_top or c.radius <= s.margin or cell.distance(.zero) <= s.spawn_rings) return null;
    const xz = cell.toWorld(world.hex_size);
    var rng: Rng = .init(s.seed, cell, 0);
    if (rng.unit() >= s.odds * s.noise.level(s.levels, xz[0], xz[1])) return null;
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
        .radius = c.radius - s.margin,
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
        // Lowest first: past the world's top, the rest clear too.
        if (p.y >= world.max_height + clearance) return true;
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

/// Every cell of the field, `height(cell)` high, its top `radius`.
fn testField(height: fn (Hex) f32, radius: f32) CellField {
    var f: CellField = .{ .center = .zero, .cells = @splat(null) };
    var buf: [Hex.rangeCount(CellField.rings)]Hex = undefined;
    const side = 2 * CellField.rings + 1;
    for (Hex.spiral(.zero, CellField.rings, &buf)) |h| {
        f.cells[@intCast((h.q + CellField.rings) * side + h.r + CellField.rings)] = .{ .height = height(h), .radius = radius };
    }
    return f;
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

/// Every vertex and tri middle of `t` but its trunk's.
fn expectClear(library: *const TreeLibrary, field: *const CellField, t: Tree, clearance: f32) !void {
    const shape = library.of(t);
    for (shape.tris[shape.n_trunk..]) |tri| {
        const c = shape.corners(tri);
        const mid = c[0].add(c[1]).add(c[2]).scale(1.0 / 3.0);
        for (c ++ [_]Vec3{mid}) |p| {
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
        const f = testField(height, 1.3);
        const t = fit(s, &library, &f, cell) orelse return error.NoTree;
        try testing.expectApproxEqAbs(1.15, t.radius, 1e-5);
        try expectClear(&library, &f, t, s.clearance);
    }
    try testing.expectEqual(null, fit(s, &library, &testField(pit, 1.3), cell));
}

test "a slope turns some trees away: the fit is what keeps them clear" {
    const library = try TreeLibrary.parse(testing.allocator, test_data.tree_bytes);
    defer library.deinit();
    const f = testField(slope, 1.3);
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
    try forChunk(s, &library, &field, testing.allocator, &list);
    var terrain: Terrain = .init(testing.allocator, world.chunk_radius, world.hex_size);
    defer terrain.deinit();
    try terrain.insert(try Chunk.parse(test_data.chunk_bytes));
    var own: usize = 0;
    for (list.items, 0..) |t, i| {
        own += @intFromBool(isOwn(t, .zero));
        try testing.expect(t.cell.distance(.zero) > s.spawn_rings);
        try testing.expect(t.radius <= s.max_top - s.margin);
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
    const a = testField(slope, 1.3);
    var b = a;
    b.center = Hex.toHigherRes(.{ .q = 1, .r = 0 }, world.chunk_radius);
    const side = 2 * CellField.rings + 1;
    var buf: [Hex.rangeCount(CellField.rings)]Hex = undefined;
    for (b.center.spiral(CellField.rings, &buf)) |h| {
        b.cells[@intCast((h.q - b.center.q + CellField.rings) * side + h.r - b.center.r + CellField.rings)] = .{ .height = slope(h), .radius = 1.3 };
    }
    var lists: [2]std.ArrayListUnmanaged(Tree) = @splat(.empty);
    defer for (&lists) |*l| l.deinit(testing.allocator);
    try forChunk(s, &library, &a, testing.allocator, &lists[0]);
    try forChunk(s, &library, &b, testing.allocator, &lists[1]);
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
