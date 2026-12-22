//! A chunk's props as one placement: its stones (`stones`), then its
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
const world = @import("world.zig");

/// Appends chunk `chunk`'s stones to `stone_out` and its shrooms to
/// `shroom_out`, none on the parts round an edited cell.
/// @param chunk {Chunk} the chunk, as generated with `edits`.
/// @param edits {anytype} has `fn edited(Hex) bool` and
///   `fn original(Hex) ?f32` (`Edits`).
/// @param gpa {std.mem.Allocator} for both lists.
/// @param stone_out {*std.ArrayListUnmanaged(Stone)} empty; gets the stones.
/// @param shroom_out {*std.ArrayListUnmanaged(Shroom)} gets the shrooms.
pub fn forChunk(chunk: Chunk, edits: anytype, gpa: std.mem.Allocator, stone_out: *std.ArrayListUnmanaged(Stone), shroom_out: *std.ArrayListUnmanaged(Shroom)) error{OutOfMemory}!void {
    try stones.forChunk(.{}, chunk, edits, gpa, stone_out);
    try shrooms.forChunk(.{}, chunk, edits, stone_out, gpa, shroom_out);
    stones.dropNearEdits(world.hex_size, chunk, edits, stone_out);
}

/// The mesh of `prop` alone, a `Stone` or a `Shroom`, as it's drawn up
/// close (an infant at its only level).
/// @returns {PropMesh} free with `deinit`.
pub fn nearMesh(gpa: std.mem.Allocator, prop: anytype, style: ChunkMesh.Style) error{OutOfMemory}!PropMesh {
    return switch (@TypeOf(prop)) {
        Stone => stone_mesh.build(gpa, &.{prop}, .near, style),
        Shroom => shroom_mesh.build(gpa, &.{prop}, if (prop.age == .infant) .infants else .near, style),
        else => @compileError("not a prop"),
    };
}
