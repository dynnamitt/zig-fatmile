//! Test fixture: chunk 0,0 of the world in `world.zig`, as gen-ffi
//! writes it, embedded via an anonymous import that build.zig adds to
//! `core`. Tests only. gen-ffi's `fixture_is_current` test fails when it
//! goes stale; `UPDATE_FIXTURE=1 cargo test` (in `gen-ffi/`) remakes it.
//! Also the stand-ins for `Edits` that placement tests build chunks with.
const std = @import("std");
const CellField = @import("CellField.zig");
const Chunk = @import("Chunk.zig");
const Forest = @import("Forest.zig");
const Hex = @import("Hex.zig");
const TreeShape = @import("TreeShape.zig");
const Species = TreeShape.Species;
const placed_trees = @import("trees.zig");
const world = @import("world.zig");

pub const chunk_bytes = @embedFile("chunk_0_0");
/// The cells of chunk 0,0 and the 6 round it (`ac_cells_round`).
pub const cells_round_bytes = @embedFile("cells_round_0_0");
/// A few trees of each species in turn, as `fl_tree` gives them.
pub const trees = split(Species.first_young * trees_per_species, @embedFile("trees"));
/// Likewise of each young species.
const undergrowth = split((Species.count - Species.first_young) * plants_per_species, @embedFile("undergrowth"));
const trees_per_species = 6;
const plants_per_species = 2;

/// The `n` plants of a fixture, each after its length.
fn split(comptime n: usize, comptime all: []const u8) [n][]const u8 {
    var out: [n][]const u8 = undefined;
    var at: usize = 0;
    for (&out) |*t| {
        const len = Chunk.readInt(u32, all, at);
        t.* = all[at + 4 ..][0..len];
        at += 4 + len;
    }
    if (at != all.len) @compileError("a fixture holds another number of plants");
    return out;
}

/// Stands in for `fl_tree` where trees are grown (`Forest`): any seed gives
/// one of the fixtures' plants, of the species asked for, in no other pose.
pub const Grower = struct {
    pub fn grow(_: Grower, species: Species, seed: u32, _: ?TreeShape.Pose) ?[]const u8 {
        const i = @backingInt(species);
        if (i >= Species.first_young) return undergrowth[(i - Species.first_young) * plants_per_species + seed % plants_per_species];
        return trees[i * trees_per_species + seed % trees_per_species];
    }
    pub fn free(_: Grower, _: []const u8) void {}
};

/// The trees over chunk 0,0, grown by `Grower`.
pub const Woods = struct {
    forest: Forest,
    list: std.ArrayListUnmanaged(placed_trees.Planted) = .empty,
    /// How many of them, the first, stand on the chunk itself.
    own: usize = 0,

    pub fn init(settings: placed_trees.Settings) !Woods {
        var w: Woods = .{ .forest = .init(std.testing.allocator, settings) };
        errdefer w.deinit();
        try w.forest.add(.zero, try .init(.zero, cells_round_bytes));
        while (!w.forest.ready(.zero)) try w.forest.growNext(.zero, Grower{});
        w.own = try w.forest.over(.zero, std.testing.allocator, &w.list);
        return w;
    }
    pub fn deinit(w: *Woods) void {
        w.list.deinit(std.testing.allocator);
        w.forest.deinit();
    }
    pub fn grove(w: *const Woods) placed_trees.Grove {
        return .{ .trees = w.list.items };
    }
};

/// Trees everywhere, of any trunk.
pub const wooded: placed_trees.Settings = .{ .pool = .{ .wood_levels = everywhere, .clump_levels = everywhere, .wood_odds = 0.4 } };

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

/// gen-ffi's species in order, a line each: its name and its `max_reach`
/// (kept by its `species_table_is_current`).
pub const species_table = @embedFile("species");
/// flora.rs's `Pose`, a line a field: its name and offset (kept by its
/// `pose_table_is_current`).
pub const pose_table = @embedFile("pose");
/// Likewise its `ShownHabit` (`habit_table_is_current`).
pub const habit_table = @embedFile("habit");

/// Expects `table` to list `T`'s fields in order, each as `name\toffset`.
pub fn expectLayout(comptime T: type, table: []const u8) !void {
    var lines = std.mem.tokenizeScalar(u8, table, '\n');
    inline for (@typeInfo(T).@"struct".field_names) |name| {
        try std.testing.expectEqualStrings(std.fmt.comptimePrint("{s}\t{d}", .{ name, @offsetOf(T, name) }), lines.next().?);
    }
    try std.testing.expectEqual(null, lines.next());
}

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
