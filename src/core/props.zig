//! A chunk's props as one placement, on ground its trees (`trees`) already
//! stand on: its stones (`stones`), then its shrooms (`shrooms`, which take
//! some stones' places, and drop those at a trunk), then the undergrowth
//! (`undergrowth`, under whose stems pebbles and infants go). Last go the stones a
//! stored dig clears (`stones.dropNearEdits`) and those the player picked up
//! (`Picked.drop`), so all else was placed against the stones as placed. Call
//! this, not the parts alone: a dug chunk then holds just what a fresh build
//! with its edits would.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const ChunkMesh = @import("ChunkMesh.zig");
const Params = @import("Params.zig");
const Picked = @import("Picked.zig");
const Plant = @import("Plant.zig");
const PropMesh = @import("PropMesh.zig");
const Shroom = @import("Shroom.zig");
const Stone = @import("Stone.zig");
const shroom_mesh = @import("shroom_mesh.zig");
const shrooms = @import("shrooms.zig");
const stone_mesh = @import("stone_mesh.zig");
const stones = @import("stones.zig");
const trees = @import("trees.zig");
const undergrowth = @import("undergrowth.zig");
const world = @import("world.zig");

/// What stands on a chunk but its trees.
pub const Placed = struct {
    stones: std.ArrayListUnmanaged(Stone) = .empty,
    shrooms: std.ArrayListUnmanaged(Shroom) = .empty,
    /// Its young plants, to be grown (`Sprouts`).
    plants: std.ArrayListUnmanaged(Plant) = .empty,

    pub fn deinit(p: *Placed, gpa: std.mem.Allocator) void {
        p.stones.deinit(gpa);
        p.shrooms.deinit(gpa);
        p.plants.deinit(gpa);
    }
};

/// Places chunk `chunk`'s props, none on the parts round an edited cell.
/// @param seeds {world.Seeds} the world's.
/// @param params {*const Params} what they're placed by.
/// @param chunk {Chunk} the chunk, as generated with `edits`.
/// @param edits {anytype} has `fn edited(Hex) bool` and
///   `fn original(Hex) ?f32` (`Edits`).
/// @param picked {*const Picked} the stones that are gone.
/// @param grove {trees.Grove} the trees over the chunk (`Forest.over`).
/// @param gpa {std.mem.Allocator} for the lists of `out`.
/// @param out {*Placed} gets the props; what it held goes.
pub fn forChunk(seeds: world.Seeds, params: *const Params, chunk: Chunk, edits: anytype, picked: *const Picked, grove: trees.Grove, gpa: std.mem.Allocator, out: *Placed) error{OutOfMemory}!void {
    out.stones.clearRetainingCapacity();
    out.shrooms.clearRetainingCapacity();
    out.plants.clearRetainingCapacity();
    var obstacles: std.ArrayListUnmanaged(Shroom) = .empty;
    defer obstacles.deinit(gpa);
    const for_shrooms: shrooms.Settings = .of(seeds, params);
    try stones.forChunk(.of(seeds, params), chunk, edits, gpa, &out.stones);
    try shrooms.placeObstacles(for_shrooms, chunk, edits, grove, gpa, &obstacles);
    try shrooms.forChunk(for_shrooms, chunk, edits, grove, obstacles.items, &out.stones, gpa, &out.shrooms);
    try undergrowth.forChunk(.of(seeds, params), chunk, edits, grove, obstacles.items, &out.stones, &out.shrooms, gpa, &out.plants);
    stones.dropNearEdits(world.hex_size, chunk, edits, &out.stones);
    picked.drop(&out.stones);
}

/// The mesh of `prop` alone, a `Stone` or a `Shroom`, as it's drawn up
/// close (an infant at its only level).
/// @returns {PropMesh} free with `deinit`.
pub fn nearMesh(gpa: std.mem.Allocator, prop: anytype, style: ChunkMesh.Style) error{OutOfMemory}!PropMesh {
    return switch (@TypeOf(prop)) {
        Stone => stone_mesh.build(gpa, &.{prop}, .near, style, 0), // only entities come here, never a pebble
        Shroom => shroom_mesh.build(gpa, &.{prop}, .closeUp(prop), style),
        else => @compileError("not a prop"),
    };
}

/// Whether `prop`, a `Stone` or a `Shroom`, is decor: a pebble under
/// `pool.decor_reach`, or an infant shroom. Decor takes no entity, focus or pick-up.
pub fn isDecor(pool: *const stones.Pool, prop: anytype) bool {
    return switch (@TypeOf(prop)) {
        Stone => prop.form.reach < pool.decor_reach,
        Shroom => !prop.isObstacle(),
        else => @compileError("not a prop"),
    };
}

/// Moves the decor of `placed` to `decor`, each list keeping its order.
/// @param decor {*Placed} cleared first; its plants stay empty.
pub fn splitDecor(pool: *const stones.Pool, placed: *Placed, gpa: std.mem.Allocator, decor: *Placed) error{OutOfMemory}!void {
    decor.stones.clearRetainingCapacity();
    decor.shrooms.clearRetainingCapacity();
    decor.plants.clearRetainingCapacity();
    inline for (.{ "stones", "shrooms" }) |field| {
        const list = &@field(placed, field);
        var kept: usize = 0;
        for (list.items) |p| {
            if (isDecor(pool, p)) {
                try @field(decor, field).append(gpa, p);
            } else {
                list.items[kept] = p;
                kept += 1;
            }
        }
        list.items.len = kept;
    }
}

const testing = std.testing;
const Biome = @import("Biomes.zig").Biome;
const Hex = @import("Hex.zig");
const Traits = @import("Traits.zig");
const rock = @import("rock").minerals;
const test_data = @import("test_data.zig");

test "among trees: no stone or shroom meets a trunk, branch or leaf, and no plant a trunk" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    // A thick grove of thick trunks, so stones meet some.
    var woods: test_data.Woods = try .init(.{ .pool = .{ .trunk_margin = 0.1, .min_trunk = 1, .wood_levels = test_data.everywhere, .clump_levels = test_data.everywhere, .wood_odds = 1 } });
    defer woods.deinit();
    const grove = woods.grove();
    try testing.expect(grove.trees.len >= 5);
    var with: [2]usize = undefined;
    var without: [2]usize = undefined;
    for ([_]trees.Grove{ grove, .none }, [_]*[2]usize{ &with, &without }) |g, counts| {
        var placed: Placed = .{};
        defer placed.deinit(testing.allocator);
        try forChunk(.{}, &.neutral, chunk, test_data.NoEdits{}, &.empty, g, testing.allocator, &placed);
        try testing.expectEqual(g.trees.len > 0, placed.plants.items.len > 0);
        for (placed.plants.items) |p| try testing.expect(!g.atTrunk(p.at, p.reach() / 2));
        counts.* = .{ placed.stones.items.len, placed.shrooms.items.len };
        for (placed.stones.items) |st| try testing.expect(!g.meets(st.center, st.form.reach, st.center.y + st.form.height));
        for (placed.shrooms.items) |sh| try testing.expect(!g.meets(sh.center, sh.reach(), sh.topY()));
    }
    // Since the infants stray round the older shrooms, none here stands near a trunk.
    try testing.expect(with[0] < without[0] and with[1] <= without[1]);
}

/// Every biome with `b`'s traits, so the fixture is all of it.
fn allAs(b: Biome) Params {
    return .{ .biomes = .initFill(Traits.biomes.get(b)) };
}

/// How many stones, infants, youth, adults, ancients and plants there are.
const Counts = struct {
    stones: usize,
    shrooms: [4]usize = @splat(0),
    plants: usize,

    fn of(p: Placed) Counts {
        var c: Counts = .{ .stones = p.stones.items.len, .plants = p.plants.items.len };
        for (p.shrooms.items) |s| c.shrooms[@backingInt(s.form.age)] += 1;
        return c;
    }
};

test "neutral traits change nothing: the fixture's props as they were before biomes had any" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var tree_settings = test_data.wooded;
    tree_settings.land = .{ .table = .initFill(.{ .tree_growth = Traits.biomes.get(.yellow).tree_growth }) };
    var woods: test_data.Woods = try .init(tree_settings);
    defer woods.deinit();
    var placed: Placed = .{};
    defer placed.deinit(testing.allocator);
    try forChunk(.{}, &.neutral, chunk, test_data.NoEdits{}, &.empty, woods.grove(), testing.allocator, &placed);
    try testing.expectEqual(23, woods.list.items.len);
    try testing.expectEqual(Counts{ .stones = 593, .shrooms = .{ 24, 5, 2, 0 }, .plants = 19 }, Counts.of(placed));
    // Where they stand and how big they are, all in one.
    var sums: [3]f32 = @splat(0);
    for (placed.stones.items) |s| sums[0] += s.form.reach * (s.center.x - s.center.z);
    for (placed.shrooms.items) |s| sums[1] += s.reach() * (s.center.x - s.center.z);
    for (placed.plants.items) |s| sums[2] += s.height * (s.at.x - s.at.z);
    for (sums, [_]f32{ 604.04, -82.00, 251.75 }) |got, was| try testing.expectApproxEqAbs(was, got, 0.05);
}

/// Sum of the stones' reach squared: how much ground they cover.
fn coverSum(p: Placed) f32 {
    var sum: f32 = 0;
    for (p.stones.items) |s| sum += s.form.reach * s.form.reach;
    return sum;
}

fn meanReach(p: Placed) f32 {
    var sum: f32 = 0;
    for (p.stones.items) |s| sum += s.form.reach;
    return sum / @as(f32, @floatFromInt(p.stones.items.len));
}

test "each biome shows its extremes on the same ground" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var woods: test_data.Woods = try .init(test_data.wooded);
    defer woods.deinit();
    var placed: Placed = .{};
    defer placed.deinit(testing.allocator);
    try forChunk(.{}, &.neutral, chunk, test_data.NoEdits{}, &.empty, woods.grove(), testing.allocator, &placed);
    const plain: Counts = .of(placed);
    const plain_reach = meanReach(placed);
    const plain_cover = coverSum(placed);
    var yellow_reach: f32 = 0;
    var yellow_cover: f32 = 0;
    var all: std.EnumArray(Biome, Counts) = undefined;
    for (std.enums.values(Biome)) |b| {
        try forChunk(.{}, &allAs(b), chunk, test_data.NoEdits{}, &.empty, woods.grove(), testing.allocator, &placed);
        all.set(b, .of(placed));
        if (b == .yellow) {
            yellow_reach = meanReach(placed);
            yellow_cover = coverSum(placed);
        }
        // A rare mineral with a home there is the commonest.
        var minerals: std.EnumArray(rock.Kind, usize) = .initFill(0);
        for (placed.stones.items) |s| minerals.getPtr(s.form.mineral).* += 1;
        const most: rock.Kind = switch (b) {
            .blue => .basalt,
            .purple => .quartz,
            .red => .malachite,
            .yellow => .sulphur,
            .cyan => .rhodonite,
        };
        for (minerals.values) |n| try testing.expect(n <= minerals.get(most));
    }
    try testing.expect(5 * all.get(.blue).stones < plain.stones and all.get(.blue).plants > 3 * plain.plants / 2);
    try testing.expectEqual(0, all.get(.purple).plants);
    try testing.expect(all.get(.red).stones > 2 * plain.stones);
    try testing.expectEqual(@as([4]usize, @splat(0)), all.get(.red).shrooms);
    try testing.expect(yellow_cover > plain_cover and yellow_reach > 1.4 * plain_reach);
    const old = all.get(.cyan).shrooms;
    try testing.expect(old[2] + old[3] > 3 * (plain.shrooms[2] + plain.shrooms[3]) and old[3] > 0);
}

test "a dig only takes props away, in every biome" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var woods: test_data.Woods = try .init(test_data.wooded);
    defer woods.deinit();
    for (std.enums.values(Biome)) |b| {
        const params = allAs(b);
        var all: Placed = .{};
        defer all.deinit(testing.allocator);
        try forChunk(.{}, &params, chunk, test_data.NoEdits{}, &.empty, woods.grove(), testing.allocator, &all);
        for ([_]Hex{ .zero, .{ .q = 3, .r = -2 }, .{ .q = -4, .r = 1 } }) |dug| {
            var left: Placed = .{};
            defer left.deinit(testing.allocator);
            try forChunk(.{}, &params, chunk, test_data.OneCell{ .cell = dug }, &.empty, woods.grove(), testing.allocator, &left);
            // In order: each list is the whole one, less some of it.
            inline for (.{ all.stones.items, all.shrooms.items, all.plants.items }, .{ left.stones.items, left.shrooms.items, left.plants.items }) |was, is| {
                var next: usize = 0;
                for (was) |p| {
                    if (next < is.len and std.meta.eql(p, is[next])) next += 1;
                }
                try testing.expectEqual(is.len, next);
            }
            try testing.expect(left.stones.items.len <= all.stones.items.len);
        }
    }
}

test "splitDecor: pebbles and infants out, in order, nothing lost" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var placed: Placed = .{};
    defer placed.deinit(testing.allocator);
    try forChunk(.{}, &.neutral, chunk, test_data.NoEdits{}, &.empty, .none, testing.allocator, &placed);
    const pool: stones.Pool = .{};
    const n_stones = placed.stones.items.len;
    const n_shrooms = placed.shrooms.items.len;
    var expected: std.ArrayListUnmanaged(Stone) = .empty;
    defer expected.deinit(testing.allocator);
    for (placed.stones.items) |s| if (s.form.reach < pool.decor_reach) try expected.append(testing.allocator, s);
    var decor: Placed = .{};
    defer decor.deinit(testing.allocator);
    try splitDecor(&pool, &placed, testing.allocator, &decor);
    try testing.expectEqual(n_stones, placed.stones.items.len + decor.stones.items.len);
    try testing.expectEqual(n_shrooms, placed.shrooms.items.len + decor.shrooms.items.len);
    for (decor.stones.items) |s| try testing.expect(isDecor(&pool, s));
    for (decor.shrooms.items) |s| try testing.expect(isDecor(&pool, s));
    for (placed.stones.items) |s| try testing.expect(!isDecor(&pool, s));
    for (placed.shrooms.items) |s| try testing.expect(!isDecor(&pool, s));
    try testing.expectEqualSlices(Stone, expected.items, decor.stones.items);
    try testing.expect(decor.stones.items.len * 10 > n_stones * 4);
}
