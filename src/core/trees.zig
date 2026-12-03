//! Where trees grow: in groves over a chunk's terrain, after its stones and
//! shrooms, and what kind by how high they stand.
//!
//! The game's own noise (`Settings.noise`, an `Fbm` with its own seed and
//! the infant shrooms' scale and levels) gives a `level` in `0..1`: 0
//! outside a grove, rising to 1 inside. Each own cell rolls once, at `odds`
//! × the level at its centre, and a cell that rolled tries up to `tries`
//! spots over its parts (by area seen from above) for one tree: on a part no
//! steeper than `min_up` allows, its stem inside the part's edges seen from
//! above, clear of every big shroom's cap and of the trees already placed
//! (`spacing`). At most one tree per cell, so a grove's trees stand a few
//! metres apart and the ground between them stays open.
//!
//! **By altitude** (`kindAt`): at or below `world.plain_height` (the
//! plains) a perfect christmas gran; from there up to `slim_from` a mix of
//! the other kinds, the slim gran ever more likely; above it only the slim gran.
//!
//! **Digs only take trees away**, as for big shrooms: a tree is placed on
//! the ground as generated (`Edits.original`) against every big shroom as
//! generated (`shrooms.big`), so the same trees stand whatever is dug; the
//! stones and infants round their stems go; then those on a part touching a
//! dug cell are dropped. `clearedBy` names the ones a new dig clears.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const Fbm = @import("Fbm.zig");
const Hex = @import("Hex.zig");
const Part = @import("Part.zig");
const Rng = @import("Rng.zig");
const Shroom = @import("Shroom.zig");
const Species = @import("Species.zig");
const Stone = @import("Stone.zig");
const Terrain = @import("Terrain.zig");
const Tree = @import("Tree.zig");
const Vec3 = @import("vec.zig").Vec3;
const gran = @import("gran.zig");
const shrooms = @import("shrooms.zig");
const palette = @import("palette.zig");
const world = @import("world.zig");

pub const Settings = struct {
    /// Seeds every random draw.
    seed: u32 = world.tree_seed,
    /// Where the groves are: the infant shrooms' scale.
    noise: Fbm = .{ .seed = world.tree_seed, .scale = 24 },
    /// Noise levels, mapped to `0..1` (`Fbm.level`): the infant shrooms'.
    levels: [2]f32 = .{ 0.55, 0.72 },
    /// Odds a cell holds a tree where the level is 1.
    odds: f32 = 0.8,
    /// Hex size of the terrain (centre to corner).
    hex_size: f32 = world.hex_size,
    /// Rings of cells per chunk, to tell own cells from others.
    chunk_radius: u32 = world.chunk_radius,
    /// At or below this height only perfect christmas grans grow.
    plain_height: f32 = world.plain_height,
    /// At or above this height only slim grans grow; below it, down to
    /// `plain_height`, their odds fall to 0.
    slim_from: f32 = 16,
    /// The flattest a part must be: its normal's y at least this (about 35°).
    min_up: f32 = 0.82,
    /// Spots tried per cell.
    tries: u32 = 8,
    /// Ground kept between the stem and its part's edges, or a stone or infant.
    stem_margin: f32 = 0.1,
    /// Two trees' stems keep this fraction of their reaches' sum apart: their
    /// lower fronds may mesh.
    spacing: f32 = 0.6,
    /// A tree keeps its stem out of a big shroom's cap by this much more.
    cap_margin: f32 = 0.3,
    /// Light on a tree, and the tone of its needles.
    shade: [2]f32 = .{ 0.85, 1 },
    tone: [2]f32 = .{ 0.8, 1.15 },
    /// How much the tone leans dark on low ground and light on high
    /// (`Species.leanTone`), as the shrooms' caps do: 0 none.
    tone_bias: f32 = 1,
    /// Where the ground turns from teal to sand (`palette.ground`): below
    /// `blue_from` every tree is green, from `blue_to` up every tree is blue,
    /// and between the odds of blue rise evenly, so both grow there.
    blue_from: f32 = 14,
    blue_to: f32 = 24,
    /// The terrain's height range, which tones lean by.
    min_height: f32 = world.min_height,
    max_height: f32 = world.max_height,
};

/// The kind of tree at height `y`, from a draw `u` in `0..1`.
pub fn kindAt(s: Settings, y: f32, u: f32) Tree.Kind {
    if (y <= s.plain_height) return .perfect_xmas;
    const slim = std.math.clamp((y - s.plain_height) / (s.slim_from - s.plain_height), 0, 1);
    if (u < slim) return .slim_gran;
    // The rest spread evenly over the other mid kinds.
    const mid = [_]Tree.Kind{ .golden_xmas, .furu, .young_gran, .old_heavy };
    const v = (u - slim) / (1 - slim);
    return mid[@min(mid.len - 1, @as(usize, @intFromFloat(v * mid.len)))];
}

/// Appends chunk `chunk`'s trees to `out`, and removes from `stone_list`
/// and `shroom_list` the stones and infants round their stems. Part of
/// `props.forChunk`, after the shrooms.
/// @param edits {anytype} has `fn edited(Hex) bool` and
///   `fn original(Hex) ?f32` (`Edits`).
/// @param bigs {[]const Shroom} the chunk's `shrooms.big`, with the same edits.
pub fn forChunk(s: Settings, chunk: Chunk, edits: anytype, bigs: []const Shroom, stone_list: *std.ArrayListUnmanaged(Stone), shroom_list: *std.ArrayListUnmanaged(Shroom), gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Tree)) error{OutOfMemory}!void {
    const first = out.items.len;
    for (chunk.cells, 0..) |c, i| {
        const cell = c.hex();
        var rng = Rng.init(s.seed, cell, 0);
        const at = cell.toWorld(s.hex_size);
        if (!(rng.unit() < s.odds * s.noise.level(s.levels, at[0], at[1]))) continue;
        var t = fit(s, chunk, i, edits, bigs, out.items[first..], &rng) orelse continue;
        // Drawn after the fit, so the colour never moves a tree.
        t.needles = needlesAt(s, t.center.y, rng.unit());
        try out.append(gpa, t);
    }
    const placed = out.items[first..];

    var kept: usize = 0;
    for (stone_list.items) |st| {
        if (nearStem(s, placed, st.center, st.reach)) continue;
        stone_list.items[kept] = st;
        kept += 1;
    }
    stone_list.shrinkRetainingCapacity(kept);
    kept = 0;
    for (shroom_list.items) |sh| {
        if (sh.age == .infant and nearStem(s, placed, sh.center, sh.reach())) continue;
        shroom_list.items[kept] = sh;
        kept += 1;
    }
    shroom_list.shrinkRetainingCapacity(kept);

    kept = first;
    for (placed) |t| {
        const part: Part = .of(chunk.cellTris(chunk.cellIndex(t.cell).?), t.part);
        if (part.touchesEdit(s.hex_size, edits)) continue;
        out.items[kept] = t;
        kept += 1;
    }
    out.shrinkRetainingCapacity(kept);
}

/// Whether a dig of `cell` clears `tree`: whether its part touches `cell`
/// (`Terrain.partTouches`), as for shrooms.
pub fn clearedBy(terrain: *const Terrain, cell: Hex, tree: Tree) bool {
    return terrain.partTouches(tree.cell, tree.part, cell);
}

/// A tree's needle colour at height `y`, from a draw `u` in `0..1`: green
/// on the teal ground, blue on the sand, either in the borderland between.
pub fn needlesAt(s: Settings, y: f32, u: f32) u32 {
    const blue = std.math.clamp((y - s.blue_from) / (s.blue_to - s.blue_from), 0, 1);
    return if (u < blue) palette.needles_blue else palette.needles;
}

/// Whether something at `at` reaching `reach` crowds a tree's stem.
fn nearStem(s: Settings, placed: []const Tree, at: Vec3, reach: f32) bool {
    for (placed) |t| {
        if (t.center.planDistance(at) < t.stemRadius() + reach + s.stem_margin) return true;
    }
    return false;
}

/// Own cell `i`'s tree, if one of `tries` spots fits.
fn fit(s: Settings, chunk: Chunk, i: usize, edits: anytype, bigs: []const Shroom, placed: []const Tree, rng: *Rng) ?Tree {
    const c: shrooms.CellParts = .of(s.hex_size, chunk, i, edits);
    for (0..s.tries) |_| {
        const k, const spot = c.pick(rng);
        const kind_draw = rng.unit();
        const size = rng.unit();
        const turn = rng.range(.{ 0, std.math.tau });
        const shade = rng.range(s.shade);
        const tone_draw = rng.unit();
        const n = c.parts[k].normal();
        if (n.y < s.min_up) continue;
        const base: Vec3 = .{ .x = spot.x, .y = shrooms.heightOn(&c.parts[k], n, spot.x, spot.z), .z = spot.z };
        const kind = kindAt(s, base.y, kind_draw);
        const look = kind.look();
        var t: Tree = .{
            .kind = kind,
            .cell = c.cell,
            .part = k,
            .center = base,
            .height = std.math.lerp(look.height[0], look.height[1], size),
            .girth = look.girth,
            .turn = turn,
            .reach = 0,
            .sink = 0,
            .shade = shade,
            .tone = Species.leanTone(s.tone, s.tone_bias, (base.y - s.min_height) / (s.max_height - s.min_height), tone_draw),
        };
        t.reach = Tree.baseReach(kind) * t.scale() * t.girth;
        t.sink = t.stemRadius() * shrooms.tanOf(n);
        const edges = c.plans[k].inward(Vec3.up);
        if (!c.plans[k].insideBy(&edges, spot, t.stemRadius() + s.stem_margin)) continue;
        if (crowded(s, t, bigs, placed)) continue;
        return t;
    }
    return null;
}

/// Whether `t` stands in a big shroom's way or too near a tree.
fn crowded(s: Settings, t: Tree, bigs: []const Shroom, placed: []const Tree) bool {
    for (bigs) |b| {
        if (b.center.planDistance(t.center) < b.cap_reach + t.stemRadius() + s.cap_margin) return true;
    }
    for (placed) |o| {
        if (o.center.planDistance(t.center) < s.spacing * (o.reach + t.reach)) return true;
    }
    return false;
}

const testing = std.testing;
const test_data = @import("test_data.zig");
const NoEdits = test_data.NoEdits;
const OneDig = test_data.OneDig;

test "groves: as common as the infant shrooms' patches, about 9 trees a chunk" {
    const s: Settings = .{};
    // 40 chunks' worth of cells.
    var buf: [Hex.rangeCount(40)]Hex = undefined;
    const cells = Hex.spiral(.zero, 40, &buf);
    var lv: f32 = 0;
    var grove: f32 = 0;
    var patch: f32 = 0;
    const sh: shrooms.Settings = .{};
    for (cells) |c| {
        const at = c.toWorld(s.hex_size);
        const l = s.noise.level(s.levels, at[0], at[1]);
        lv += l;
        grove += @floatFromInt(@intFromBool(l > 0));
        patch += @floatFromInt(@intFromBool(sh.noise.level(sh.levels, at[0], at[1]) > 0));
    }
    const n: f32 = @floatFromInt(cells.len);
    try testing.expectApproxEqAbs(patch / n, grove / n, 0.1);
    // Rolled, before any spot is tried; most fit.
    const rolled = lv / n * @as(f32, @floatFromInt(Hex.rangeCount(s.chunk_radius))) * s.odds;
    try testing.expect(rolled > 8 and rolled < 16);
}

test "kindAt: perfect on the plains, slim high up, a mix between" {
    const s: Settings = .{};
    for (0..10) |i| {
        const u = @as(f32, @floatFromInt(i)) / 10;
        try testing.expectEqual(.perfect_xmas, kindAt(s, s.plain_height, u));
        try testing.expectEqual(.perfect_xmas, kindAt(s, 0, u));
        try testing.expectEqual(.slim_gran, kindAt(s, s.slim_from, u));
        try testing.expect(kindAt(s, s.plain_height + 0.01, u) != .perfect_xmas);
    }
    // Half way up, about half are slim.
    var slim: usize = 0;
    for (0..100) |i| slim += @intFromBool(kindAt(s, (s.plain_height + s.slim_from) / 2, (@as(f32, @floatFromInt(i)) + 0.5) / 100) == .slim_gran);
    try testing.expectEqual(50, slim);
    try testing.expectEqual(.old_heavy, kindAt(s, s.plain_height + 0.01, 0.999));
}

test "needlesAt: green on the teal, blue on the sand, both between" {
    const s: Settings = .{};
    var blue: usize = 0;
    for (0..100) |i| {
        const u = (@as(f32, @floatFromInt(i)) + 0.5) / 100;
        try testing.expectEqual(palette.needles, needlesAt(s, s.blue_from, u));
        try testing.expectEqual(palette.needles_blue, needlesAt(s, s.blue_to, u));
        blue += @intFromBool(needlesAt(s, (s.blue_from + s.blue_to) / 2, u) == palette.needles_blue);
    }
    try testing.expectEqual(50, blue);
}

const Built = struct {
    stones: std.ArrayListUnmanaged(Stone) = .empty,
    shrooms: std.ArrayListUnmanaged(Shroom) = .empty,
    trees: std.ArrayListUnmanaged(Tree) = .empty,

    fn of(chunk: Chunk, edits: anytype) !Built {
        var b: Built = .{};
        errdefer b.deinit();
        try @import("props.zig").forChunk(chunk, edits, testing.allocator, &b.stones, &b.shrooms, &b.trees);
        return b;
    }

    fn deinit(b: *Built) void {
        b.stones.deinit(testing.allocator);
        b.shrooms.deinit(testing.allocator);
        b.trees.deinit(testing.allocator);
    }
};

test "the fixture's trees: the same each build, upright on flat enough parts, apart, by altitude" {
    const s: Settings = .{};
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var a = try Built.of(chunk, NoEdits{});
    defer a.deinit();
    var b = try Built.of(chunk, NoEdits{});
    defer b.deinit();
    try testing.expectEqualSlices(Tree, a.trees.items, b.trees.items);
    // Two groves: 9 trees, none on the plains (the chunk's lowest cell is above them).
    try testing.expect(a.trees.items.len > 5);
    for (a.trees.items, 0..) |t, i| {
        const part = Part.of(chunk.cellTris(chunk.cellIndex(t.cell).?), t.part);
        const n = part.normal();
        try testing.expect(n.y >= s.min_up);
        try testing.expectApproxEqAbs(shrooms.heightOn(&part, n, t.center.x, t.center.z), t.center.y, 1e-3);
        if (t.center.y <= s.plain_height) try testing.expectEqual(.perfect_xmas, t.kind);
        if (t.center.y >= s.slim_from) try testing.expectEqual(.slim_gran, t.kind);
        for (a.trees.items[i + 1 ..]) |o| {
            try testing.expect(!o.cell.eql(t.cell));
            try testing.expect(o.center.planDistance(t.center) >= s.spacing * (o.reach + t.reach) - 1e-4);
        }
        for (a.stones.items) |st| try testing.expect(t.center.planDistance(st.center) >= t.stemRadius() + st.reach + s.stem_margin - 1e-4);
        for (a.shrooms.items) |sh| {
            if (sh.age == .infant) {
                try testing.expect(t.center.planDistance(sh.center) >= t.stemRadius() + sh.reach() + s.stem_margin - 1e-4);
            } else {
                try testing.expect(t.center.planDistance(sh.center) >= sh.cap_reach + t.stemRadius() + s.cap_margin - 1e-4);
            }
        }
    }
}

test "a dig only takes trees away: those whose parts touch it, as clearedBy names" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var before = try Built.of(chunk, NoEdits{});
    defer before.deinit();
    var terrain: Terrain = .init(testing.allocator, world.chunk_radius, world.hex_size);
    defer terrain.deinit();
    try terrain.insert(chunk);
    var cleared: usize = 0;
    for (before.trees.items[0..@min(8, before.trees.items.len)]) |t| {
        for ([_]Hex{t.cell} ++ t.cell.neighbors()) |cell| {
            const ci = chunk.cellIndex(cell) orelse continue;
            // The chunk as generated; the edit only marks the cell dug, which
            // is all placement reads of it.
            const edit: OneDig = .{ .cell = cell, .height = chunk.cells[ci].height };
            var after = try Built.of(chunk, edit);
            defer after.deinit();
            var expect: std.ArrayListUnmanaged(Tree) = .empty;
            defer expect.deinit(testing.allocator);
            for (before.trees.items) |o| {
                if (clearedBy(&terrain, cell, o)) cleared += 1 else try expect.append(testing.allocator, o);
            }
            try testing.expectEqualSlices(Tree, expect.items, after.trees.items);
        }
    }
    try testing.expect(cleared > 0);
}
