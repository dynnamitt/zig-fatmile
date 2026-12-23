//! The trees over the loaded chunks, grown one seed at a time (`trees.plant`) and
//! kept by cell. A crown reaches over the chunks beside its own, so up to
//! three chunks need one tree: it is grown for the first that asks, and freed
//! with the last.
//!
//! `add` a chunk, `growNext` until it's `ready`, then read its trees with
//! `over`; `keepOnly` lets go of the chunks no longer loaded. The caller
//! spreads the growing over frames as it likes: which chunk goes first changes
//! no tree.
const std = @import("std");
const CellField = @import("CellField.zig");
const Hex = @import("Hex.zig");
const TreeShape = @import("TreeShape.zig");
const trees = @import("trees.zig");
const world = @import("world.zig");
const Forest = @This();

/// What stands on a cell that keeps a tree.
const Spot = struct {
    /// How many chunks list the cell.
    chunks: u32 = 0,
    /// How many seeds were tried; it stays bare once that is `max_seeds`.
    tried: u32 = 0,
    planted: ?trees.Planted = null,
};

/// One chunk's cells with trees that may reach over it, its own first, and
/// the ground round it.
const Plan = struct { cells: []const Hex, field: *CellField };

gpa: std.mem.Allocator,
settings: trees.Settings,
spots: std.AutoArrayHashMapUnmanaged(Hex, Spot),
plans: std.AutoArrayHashMapUnmanaged(Hex, Plan),

pub fn init(gpa: std.mem.Allocator, settings: trees.Settings) Forest {
    return .{ .gpa = gpa, .settings = settings, .spots = .empty, .plans = .empty };
}

pub fn deinit(f: *Forest) void {
    f.keepOnly(&.{});
    f.plans.deinit(f.gpa);
    f.spots.deinit(f.gpa);
}

pub fn has(f: *const Forest, coord: Hex) bool {
    return f.plans.contains(coord);
}

/// Lists the trees over chunk `coord`, none of them grown yet but for those
/// its neighbours share.
/// @param coord {Hex} a chunk that isn't in the forest.
/// @param field {CellField} the cells round it.
pub fn add(f: *Forest, coord: Hex, field: CellField) error{OutOfMemory}!void {
    std.debug.assert(!f.has(coord));
    var cells: std.ArrayListUnmanaged(Hex) = .empty;
    errdefer cells.deinit(f.gpa);
    try trees.cellsOver(f.settings, &field, f.gpa, &cells);
    try f.spots.ensureUnusedCapacity(f.gpa, cells.items.len);
    try f.plans.ensureUnusedCapacity(f.gpa, 1);
    const kept = try f.gpa.create(CellField);
    errdefer f.gpa.destroy(kept);
    kept.* = field;
    const list = try cells.toOwnedSlice(f.gpa);
    for (list) |c| {
        const spot = f.spots.getOrPutAssumeCapacity(c);
        if (!spot.found_existing) spot.value_ptr.* = .{};
        spot.value_ptr.chunks += 1;
    }
    f.plans.putAssumeCapacityNoClobber(coord, .{ .cells = list, .field = kept });
}

/// Takes out every chunk but `coords`, and frees the trees none of those need.
pub fn keepOnly(f: *Forest, coords: []const Hex) void {
    var i = f.plans.count();
    while (i > 0) {
        i -= 1;
        if (Hex.indexOf(coords, f.plans.keys()[i]) != null) continue;
        const plan = f.plans.values()[i];
        f.plans.swapRemoveAt(i);
        for (plan.cells) |c| {
            const spot = f.spots.getPtr(c).?;
            spot.chunks -= 1;
            if (spot.chunks > 0) continue;
            if (spot.planted) |p| p.shape.deinit(f.gpa);
            _ = f.spots.swapRemove(c);
        }
        f.gpa.free(plan.cells);
        f.gpa.destroy(plan.field);
    }
}

/// Whether chunk `coord` is in and all of its trees are grown.
pub fn ready(f: *const Forest, coord: Hex) bool {
    const plan = f.plans.get(coord) orelse return false;
    return f.nextOf(plan) == null;
}

/// The first of `plan`'s cells with a seed left to try.
fn nextOf(f: *const Forest, plan: Plan) ?Hex {
    return for (plan.cells) |c| {
        const spot = f.spots.get(c).?;
        if (spot.planted == null and spot.tried < f.settings.max_seeds) break c;
    } else null;
}

/// Tries the next seed for the first tree that chunk `coord` misses; does
/// nothing if it's `ready`.
/// @param grower {anytype} grows the tree (`trees.plant`).
/// @returns {error.BadTree} if the generator's bytes make no sense; the cell
///   then stays bare.
pub fn growNext(f: *Forest, coord: Hex, grower: anytype) error{ BadTree, OutOfMemory }!void {
    const plan = f.plans.get(coord).?;
    const cell = f.nextOf(plan) orelse return;
    const spot = f.spots.getPtr(cell).?;
    spot.planted = trees.plant(f.settings, plan.field, cell, spot.tried, grower, f.gpa) catch |err| {
        if (err == error.BadTree) spot.tried = f.settings.max_seeds;
        return err;
    };
    spot.tried += 1;
}

/// Appends the trees that may reach over chunk `coord`, which is `ready`: its
/// own first. Their shapes stay the forest's.
/// @returns {usize} how many are its own.
pub fn over(f: *const Forest, coord: Hex, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(trees.Planted)) error{OutOfMemory}!usize {
    std.debug.assert(f.ready(coord));
    var own: usize = 0;
    for (f.plans.get(coord).?.cells) |c| {
        const planted = f.spots.get(c).?.planted orelse continue;
        try out.append(gpa, planted);
        own += @intFromBool(c.toLowerRes(world.chunk_radius).eql(coord));
    }
    return own;
}

const testing = std.testing;
const test_data = @import("test_data.zig");

/// Rolling ground, the same from wherever it's seen.
fn hills(h: Hex) CellField.Cell {
    const q: f32 = @floatFromInt(h.q);
    const r: f32 = @floatFromInt(h.r);
    return .{ .height = 15 + 3 * @sin(q * 0.6) + 2 * @cos(r * 0.9), .radius = 1.2 + 0.3 * @sin(q + 2 * r) };
}

const thick: trees.Settings = .{ .wood_levels = test_data.everywhere, .clump_levels = test_data.everywhere, .odds = 0.4 };

/// Adds chunk `coord` of `hills` and grows all its trees.
fn growAll(f: *Forest, coord: Hex) !void {
    if (!f.has(coord)) try f.add(coord, test_data.field(coord, hills));
    while (!f.ready(coord)) try f.growNext(coord, test_data.Grower{});
}

test "chunks in any order, and one alone, get the same trees; shared ones are grown once" {
    const a: Hex = .zero;
    const b: Hex = .{ .q = 1, .r = 0 };
    var lists: [3]std.ArrayListUnmanaged(trees.Planted) = @splat(.empty);
    defer for (&lists) |*l| l.deinit(testing.allocator);
    var forests: [3]Forest = undefined;
    for (&forests) |*f| f.* = .init(testing.allocator, thick);
    defer for (&forests) |*f| f.deinit();
    for (&forests, [_][]const Hex{ &.{ a, b }, &.{ b, a }, &.{a} }, &lists) |*f, order, *list| {
        for (order) |c| try growAll(f, c);
        const own = try f.over(a, testing.allocator, list);
        try testing.expect(own > 0 and own < list.items.len);
        for (list.items, 0..) |p, i| try testing.expectEqual(i < own, p.tree.cell.toLowerRes(world.chunk_radius).eql(a));
    }
    for (lists[1..]) |l| {
        try testing.expectEqual(lists[0].items.len, l.items.len);
        for (lists[0].items, l.items) |x, y| {
            try testing.expectEqual(x.tree, y.tree);
            try testing.expectEqualSlices(u8, x.shape.bytes, y.shape.bytes);
        }
    }
    // Fewer spots than both chunks list: they share some.
    const f = &forests[0];
    try testing.expect(f.spots.count() < f.plans.get(a).?.cells.len + f.plans.get(b).?.cells.len);
}

test "a tree goes with the last chunk that needs it" {
    var f: Forest = .init(testing.allocator, thick);
    defer f.deinit();
    const a: Hex = .zero;
    const b: Hex = .{ .q = 1, .r = 0 };
    try growAll(&f, a);
    const alone = f.spots.count();
    try growAll(&f, b);
    try testing.expect(f.spots.count() > alone);
    f.keepOnly(&.{a});
    try testing.expectEqual(alone, f.spots.count());
    // Those it shared with `b` are still there.
    try testing.expect(f.ready(a) and !f.has(b));
    f.keepOnly(&.{b}); // `b` isn't in: that brings nothing back
    try testing.expectEqual(0, f.spots.count());
}

test "a chunk taken out half grown leaves nothing behind" {
    var f: Forest = .init(testing.allocator, thick);
    defer f.deinit();
    try f.add(.zero, test_data.field(.zero, hills));
    try f.growNext(.zero, test_data.Grower{});
    try testing.expect(!f.ready(.zero));
    f.keepOnly(&.{});
    try testing.expectEqual(0, f.spots.count());
}

test "garbled trees are an error, once a cell, and leave it bare" {
    const Garbled = struct {
        pub fn grow(_: @This(), _: TreeShape.Species, _: u32) ?[]const u8 {
            return "FLTR?";
        }
        pub fn free(_: @This(), _: []const u8) void {}
    };
    var f: Forest = .init(testing.allocator, thick);
    defer f.deinit();
    try f.add(.zero, test_data.field(.zero, hills));
    for (0..f.spots.count()) |_| try testing.expectError(error.BadTree, f.growNext(.zero, Garbled{}));
    try testing.expect(f.ready(.zero));
}
