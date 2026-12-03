//! A chunk's props as one placement: its stones (`stones`), then its
//! shrooms (`shrooms`, which take some stones' places), then its trees
//! (`trees`, which take the places of stones and infants round their
//! stems), then the stones a
//! stored dig clears (`stones.dropNearEdits`), last so the infants were
//! placed against the stones as placed. Call this, not the parts alone: a
//! dug chunk then holds just what a fresh build with its edits would.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const Shroom = @import("Shroom.zig");
const Stone = @import("Stone.zig");
const Tree = @import("Tree.zig");
const shrooms = @import("shrooms.zig");
const stones = @import("stones.zig");
const trees = @import("trees.zig");
const world = @import("world.zig");

/// Appends chunk `chunk`'s stones to `stone_out`, its shrooms to
/// `shroom_out` and its trees to `tree_out`, none on the parts round an
/// edited cell.
/// @param chunk {Chunk} the chunk, as generated with `edits`.
/// @param edits {anytype} has `fn edited(Hex) bool` and
///   `fn original(Hex) ?f32` (`Edits`).
/// @param gpa {std.mem.Allocator} for both lists.
/// @param stone_out {*std.ArrayListUnmanaged(Stone)} empty; gets the stones.
/// @param shroom_out {*std.ArrayListUnmanaged(Shroom)} empty; gets the shrooms.
/// @param tree_out {*std.ArrayListUnmanaged(Tree)} gets the trees.
pub fn forChunk(chunk: Chunk, edits: anytype, gpa: std.mem.Allocator, stone_out: *std.ArrayListUnmanaged(Stone), shroom_out: *std.ArrayListUnmanaged(Shroom), tree_out: *std.ArrayListUnmanaged(Tree)) error{OutOfMemory}!void {
    try stones.forChunk(.{}, chunk, edits, gpa, stone_out);
    var bigs: std.ArrayListUnmanaged(Shroom) = .empty;
    defer bigs.deinit(gpa);
    try shrooms.big(.{}, chunk, edits, gpa, &bigs);
    try shrooms.forChunk(.{}, chunk, edits, bigs.items, stone_out, gpa, shroom_out);
    try trees.forChunk(.{}, chunk, edits, bigs.items, stone_out, shroom_out, gpa, tree_out);
    stones.dropNearEdits(world.hex_size, chunk, edits, stone_out);
}
