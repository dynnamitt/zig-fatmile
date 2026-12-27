//! A chunk's props as one placement, on ground its trees (`trees`) already
//! stand on: its stones (`stones`), then its shrooms (`shrooms`, which take
//! some stones' places, and drop those at a trunk), then the undergrowth
//! (`undergrowth`, under whose stems pebbles and infants go), then the stones a stored
//! dig clears (`stones.dropNearEdits`), last so the infants were
//! placed against the stones as placed, and the ones the player picked up
//! (`Picked`), last for the same reason. Call this, not the parts alone: a
//! dug chunk then holds just what a fresh build with its edits would.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const ChunkMesh = @import("ChunkMesh.zig");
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
/// @param chunk {Chunk} the chunk, as generated with `edits`.
/// @param edits {anytype} has `fn edited(Hex) bool` and
///   `fn original(Hex) ?f32` (`Edits`).
/// @param picked {*const Picked} the stones that are gone.
/// @param grove {trees.Grove} the trees over the chunk (`Forest.over`).
/// @param gpa {std.mem.Allocator} for the lists of `out`.
/// @param out {*Placed} gets the props; what it held goes.
pub fn forChunk(seeds: world.Seeds, chunk: Chunk, edits: anytype, picked: *const Picked, grove: trees.Grove, gpa: std.mem.Allocator, out: *Placed) error{OutOfMemory}!void {
    out.stones.clearRetainingCapacity();
    out.shrooms.clearRetainingCapacity();
    out.plants.clearRetainingCapacity();
    var obstacles: std.ArrayListUnmanaged(Shroom) = .empty;
    defer obstacles.deinit(gpa);
    const for_shrooms: shrooms.Settings = .seeded(seeds.shroom);
    try stones.forChunk(.seeded(seeds.stone), chunk, edits, gpa, &out.stones);
    try shrooms.placeObstacles(for_shrooms, chunk, edits, grove, gpa, &obstacles);
    try shrooms.forChunk(for_shrooms, chunk, edits, grove, obstacles.items, &out.stones, gpa, &out.shrooms);
    try undergrowth.forChunk(.seeded(seeds.undergrowth), chunk, edits, grove, obstacles.items, &out.stones, &out.shrooms, gpa, &out.plants);
    stones.dropNearEdits(world.hex_size, chunk, edits, &out.stones);
    picked.drop(&out.stones);
}

/// The mesh of `prop` alone, a `Stone` or a `Shroom`, as it's drawn up
/// close (an infant at its only level).
/// @returns {PropMesh} free with `deinit`.
pub fn nearMesh(gpa: std.mem.Allocator, prop: anytype, style: ChunkMesh.Style) error{OutOfMemory}!PropMesh {
    return switch (@TypeOf(prop)) {
        Stone => stone_mesh.build(gpa, &.{prop}, .near, style),
        Shroom => shroom_mesh.build(gpa, &.{prop}, .closeUp(prop), style),
        else => @compileError("not a prop"),
    };
}

const testing = std.testing;
const test_data = @import("test_data.zig");

test "among trees: no stone or shroom meets a trunk, branch or leaf, and no plant a trunk" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    // A thick grove of thick trunks, so both stones and shrooms meet some.
    var woods: test_data.Woods = try .init(.{ .margin = 0.1, .min_trunk = 1, .wood_levels = test_data.everywhere, .clump_levels = test_data.everywhere, .odds = 1 });
    defer woods.deinit();
    const grove = woods.grove();
    try testing.expect(grove.trees.len >= 5);
    var with: [2]usize = undefined;
    var without: [2]usize = undefined;
    for ([_]trees.Grove{ grove, .none }, [_]*[2]usize{ &with, &without }) |g, counts| {
        var placed: Placed = .{};
        defer placed.deinit(testing.allocator);
        try forChunk(.{}, chunk, test_data.NoEdits{}, &.empty, g, testing.allocator, &placed);
        try testing.expectEqual(g.trees.len > 0, placed.plants.items.len > 0);
        for (placed.plants.items) |p| try testing.expect(!g.atTrunk(p.at, p.reach() / 2));
        counts.* = .{ placed.stones.items.len, placed.shrooms.items.len };
        for (placed.stones.items) |st| try testing.expect(!g.meets(st.center, st.form.reach, st.center.y + st.form.height));
        for (placed.shrooms.items) |sh| try testing.expect(!g.meets(sh.center, sh.reach(), sh.topY()));
    }
    try testing.expect(with[0] < without[0] and with[1] < without[1]);
}
