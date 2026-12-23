//! Test fixture: chunk 0,0 of the world in `world.zig`, as gen-ffi
//! writes it, embedded via an anonymous import that build.zig adds to
//! `core`. Tests only. gen-ffi's `fixture_is_current` test fails when it
//! goes stale; `UPDATE_FIXTURE=1 cargo test` (in `gen-ffi/`) remakes it.
//! Also the stand-ins for `Edits` that placement tests build chunks with.
const std = @import("std");
const CellField = @import("CellField.zig");
const Chunk = @import("Chunk.zig");
const Hex = @import("Hex.zig");
const Species = @import("TreeShape.zig").Species;
const world = @import("world.zig");

pub const chunk_bytes = @embedFile("chunk_0_0");
/// The cells of chunk 0,0 and the 6 round it (`ac_cells_round`).
pub const cells_round_bytes = @embedFile("cells_round_0_0");
/// A few trees of each species in turn, as `fl_tree` gives them.
pub const trees: [2 * trees_per_species][]const u8 = split: {
    const all = @embedFile("trees");
    var out: [2 * trees_per_species][]const u8 = undefined;
    var at: usize = 0;
    for (&out) |*t| {
        const len = Chunk.readInt(u32, all, at);
        t.* = all[at + 4 ..][0..len];
        at += 4 + len;
    }
    if (at != all.len) @compileError("trees.bin holds another number of trees");
    break :split out;
};
const trees_per_species = 6;

/// Stands in for `fl_tree` where trees are grown (`Forest`): any seed gives
/// one of `trees`, of the species asked for.
pub const Grower = struct {
    pub fn grow(_: Grower, species: Species, seed: u32) ?[]const u8 {
        return trees[@backingInt(species) * trees_per_species + seed % trees_per_species];
    }
    pub fn free(_: Grower, _: []const u8) void {}
};

/// Noise levels (`Fbm.level`) that every point is past: a full 1 everywhere.
pub const everywhere: [2]f32 = .{ -1, -0.5 };

/// The field round chunk `coord` of a made-up world.
/// @param cellAt {fn (Hex) CellField.Cell} its cells, wherever they're seen from.
pub fn field(coord: Hex, cellAt: fn (Hex) CellField.Cell) CellField {
    var buf: [Hex.rangeCount(CellField.rings)]Hex = undefined;
    var cells: [buf.len]Chunk.Cell = undefined;
    for (coord.toHigherRes(world.chunk_radius).spiral(CellField.rings, &buf), &cells) |h, *c| {
        const cell = cellAt(h);
        c.* = .{ .q = h.q, .r = h.r, .height = cell.height, .radius = cell.radius };
    }
    return CellField.init(coord, std.mem.sliceAsBytes(&cells)) catch unreachable;
}

pub const chunk_coord: Hex = .zero;
/// apicult's cases for its seam draw rule (`ENTANGLED_SEAM_DRAWN_TABLE`),
/// copied by gen-ffi's `drawn_table_is_current`.
pub const seam_drawn_table = @embedFile("entangled_seam_drawn");

/// No cell edited.
pub const NoEdits = struct {
    pub fn edited(_: NoEdits, _: Hex) bool {
        return false;
    }
    pub fn original(_: NoEdits, _: Hex) ?f32 {
        return null;
    }
};

/// One cell edited, its height as generated unknown.
pub const OneCell = struct {
    cell: Hex,
    pub fn edited(c: OneCell, h: Hex) bool {
        return h.eql(c.cell);
    }
    pub fn original(_: OneCell, _: Hex) ?f32 {
        return null;
    }
};

/// The cells in `list` edited.
pub const EditedCells = struct {
    list: []const Hex,
    pub fn edited(e: EditedCells, h: Hex) bool {
        return Hex.indexOf(e.list, h) != null;
    }
};
