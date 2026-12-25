//! A chunk's props as one placement, on ground its trees (`trees`) already
//! stand on: its stones (`stones`), then its shrooms (`shrooms`, which take
//! some stones' places, and drop those at a trunk), then the undergrowth
//! (`undergrowth`, under whose stems pebbles and infants go), then the stones a stored
//! dig clears (`stones.dropNearEdits`), last so the infants were
//! placed against the stones as placed. Call this, not the parts alone: a
//! dug chunk then holds just what a fresh build with its edits would.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const ChunkMesh = @import("ChunkMesh.zig");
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

/// Appends chunk `chunk`'s stones to `stone_out` and its shrooms to
/// `shroom_out`, and its young plants to `plant_out`, none on the parts round an edited cell.
/// @param seeds {world.Seeds} the world's.
/// @param chunk {Chunk} the chunk, as generated with `edits`.
/// @param edits {anytype} has `fn edited(Hex) bool` and
///   `fn original(Hex) ?f32` (`Edits`).
/// @param grove {trees.Grove} the trees over the chunk (`Forest.over`).
/// @param gpa {std.mem.Allocator} for both lists.
/// @param stone_out {*std.ArrayListUnmanaged(Stone)} empty; gets the stones.
/// @param shroom_out {*std.ArrayListUnmanaged(Shroom)} gets the shrooms.
/// @param plant_out {*std.ArrayListUnmanaged(Plant)} empty; gets the young
///   plants, to be grown (`Sprouts`).
pub fn forChunk(seeds: world.Seeds, chunk: Chunk, edits: anytype, grove: trees.Grove, gpa: std.mem.Allocator, stone_out: *std.ArrayListUnmanaged(Stone), shroom_out: *std.ArrayListUnmanaged(Shroom), plant_out: *std.ArrayListUnmanaged(Plant)) error{OutOfMemory}!void {
    var bigs: std.ArrayListUnmanaged(Shroom) = .empty;
    defer bigs.deinit(gpa);
    const for_shrooms: shrooms.Settings = .seeded(seeds.shroom);
    try stones.forChunk(.seeded(seeds.stone), chunk, edits, gpa, stone_out);
    try shrooms.big(for_shrooms, chunk, edits, grove, gpa, &bigs);
    try shrooms.round(for_shrooms, chunk, edits, grove, bigs.items, stone_out, gpa, shroom_out);
    try undergrowth.forChunk(.seeded(seeds.undergrowth), chunk, edits, grove, bigs.items, stone_out, shroom_out, gpa, plant_out);
    stones.dropNearEdits(world.hex_size, chunk, edits, stone_out);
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
        var stone_list: std.ArrayListUnmanaged(Stone) = .empty;
        defer stone_list.deinit(testing.allocator);
        var shroom_list: std.ArrayListUnmanaged(Shroom) = .empty;
        defer shroom_list.deinit(testing.allocator);
        var plant_list: std.ArrayListUnmanaged(Plant) = .empty;
        defer plant_list.deinit(testing.allocator);
        try forChunk(.{}, chunk, test_data.NoEdits{}, g, testing.allocator, &stone_list, &shroom_list, &plant_list);
        try testing.expectEqual(g.trees.len > 0, plant_list.items.len > 0);
        for (plant_list.items) |p| try testing.expect(!g.atTrunk(p.at, p.reach / 2));
        counts.* = .{ stone_list.items.len, shroom_list.items.len };
        for (stone_list.items) |st| try testing.expect(!g.meets(st.center, st.reach, st.center.y + st.height));
        for (shroom_list.items) |sh| try testing.expect(!g.meets(sh.center, sh.reach(), sh.topY()));
    }
    try testing.expect(with[0] < without[0] and with[1] < without[1]);
}
