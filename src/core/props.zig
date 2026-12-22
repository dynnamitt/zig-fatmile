//! A chunk's props as one placement, on ground its trees (`trees`) already
//! stand on: its stones (`stones`) but for those at a trunk, then its
//! shrooms (`shrooms`, which take some stones' places), then the stones a
//! stored dig clears (`stones.dropNearEdits`), last so the infants were
//! placed against the stones as placed. Call this, not the parts alone: a
//! dug chunk then holds just what a fresh build with its edits would.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const ChunkMesh = @import("ChunkMesh.zig");
const PropMesh = @import("PropMesh.zig");
const Shroom = @import("Shroom.zig");
const Stone = @import("Stone.zig");
const shroom_mesh = @import("shroom_mesh.zig");
const shrooms = @import("shrooms.zig");
const stone_mesh = @import("stone_mesh.zig");
const stones = @import("stones.zig");
const trees = @import("trees.zig");
const world = @import("world.zig");

/// Appends chunk `chunk`'s stones to `stone_out` and its shrooms to
/// `shroom_out`, none on the parts round an edited cell.
/// @param chunk {Chunk} the chunk, as generated with `edits`.
/// @param edits {anytype} has `fn edited(Hex) bool` and
///   `fn original(Hex) ?f32` (`Edits`).
/// @param grove {trees.Grove} the trees over the chunk (`trees.forChunk`).
/// @param gpa {std.mem.Allocator} for both lists.
/// @param stone_out {*std.ArrayListUnmanaged(Stone)} empty; gets the stones.
/// @param shroom_out {*std.ArrayListUnmanaged(Shroom)} gets the shrooms.
pub fn forChunk(chunk: Chunk, edits: anytype, grove: trees.Grove, gpa: std.mem.Allocator, stone_out: *std.ArrayListUnmanaged(Stone), shroom_out: *std.ArrayListUnmanaged(Shroom)) error{OutOfMemory}!void {
    try stones.forChunk(.{}, chunk, edits, gpa, stone_out);
    var kept: usize = 0;
    for (stone_out.items) |st| {
        if (grove.atTrunk(st.center, st.reach)) continue;
        stone_out.items[kept] = st;
        kept += 1;
    }
    stone_out.shrinkRetainingCapacity(kept);
    try shrooms.forChunk(.{}, chunk, edits, grove, stone_out, gpa, shroom_out);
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
const CellField = @import("CellField.zig");
const Tree = @import("Tree.zig");
const TreeLibrary = @import("TreeLibrary.zig");
const test_data = @import("test_data.zig");

test "among trees: no stone or shroom meets a trunk, branch or leaf" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const library = try TreeLibrary.parse(testing.allocator, test_data.tree_bytes);
    defer library.deinit();
    const field: CellField = try .init(.zero, test_data.cells_round_bytes);
    var list: std.ArrayListUnmanaged(Tree) = .empty;
    defer list.deinit(testing.allocator);
    // A thick grove, so many of them meet.
    try trees.forChunk(.{ .levels = .{ 0, 0.01 }, .odds = 1 }, &library, &field, testing.allocator, &list);
    try testing.expect(list.items.len >= 5);
    const grove: trees.Grove = .{ .library = &library, .trees = list.items };
    var with: [2]usize = undefined;
    var without: [2]usize = undefined;
    for ([_]trees.Grove{ grove, .none }, [_]*[2]usize{ &with, &without }) |g, counts| {
        var stone_list: std.ArrayListUnmanaged(Stone) = .empty;
        defer stone_list.deinit(testing.allocator);
        var shroom_list: std.ArrayListUnmanaged(Shroom) = .empty;
        defer shroom_list.deinit(testing.allocator);
        try forChunk(chunk, test_data.NoEdits{}, g, testing.allocator, &stone_list, &shroom_list);
        counts.* = .{ stone_list.items.len, shroom_list.items.len };
        for (stone_list.items) |st| try testing.expect(!g.meets(st.center, st.reach, st.center.y + st.height));
        for (shroom_list.items) |sh| try testing.expect(!g.meets(sh.center, sh.reach(), sh.topY()));
    }
    try testing.expect(with[0] < without[0] and with[1] < without[1]);
}
