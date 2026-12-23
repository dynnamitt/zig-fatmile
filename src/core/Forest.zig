//! The trees over the loaded chunks, grown one seed at a time (`trees.plant`) and
//! kept by cell. A crown reaches over the chunks beside its own, so up to
//! three chunks need one tree: it is grown for the first that asks, and freed
//! with the last.
//!
//! `add` a chunk, `growNext` until it says there's nothing left, then read its
//! trees with `over`. The caller spreads that over frames as it likes: which
//! chunk goes first changes no tree.
const std = @import("std");
const CellField = @import("CellField.zig");
const Hex = @import("Hex.zig");
const trees = @import("trees.zig");
const Forest = @This();

/// What stands on a cell that keeps a tree.
const Spot = struct {
    /// How many chunks list the cell.
    chunks: u32 = 0,
    state: union(enum) {
        /// How many seeds were tried so far, in vain.
        waiting: u32,
        /// No seed fits: it stays bare.
        bare,
        planted: trees.Planted,
    } = .{ .waiting = 0 },
};

/// One chunk's cells with trees that may reach over it.
const Plan = struct {
    /// Its own first.
    cells: []const Hex,
    own: usize,
    /// The first cells of `cells` are settled: planted or bare.
    settled: usize,
    /// The ground round it; null once all are settled.
    field: ?*CellField,
};

gpa: std.mem.Allocator,
settings: trees.Settings,
spots: std.AutoArrayHashMapUnmanaged(Hex, Spot),
plans: std.AutoArrayHashMapUnmanaged(Hex, Plan),

pub fn init(gpa: std.mem.Allocator, settings: trees.Settings) Forest {
    return .{ .gpa = gpa, .settings = settings, .spots = .empty, .plans = .empty };
}

/// @param grower {anytype} the one its trees were grown by (`trees.plant`).
pub fn deinit(f: *Forest, grower: anytype) void {
    while (f.plans.count() > 0) f.remove(f.plans.keys()[0], grower);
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
    const own = try trees.cellsOver(f.settings, &field, f.gpa, &cells);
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
    f.plans.putAssumeCapacityNoClobber(coord, .{ .cells = list, .own = own, .settled = 0, .field = kept });
}

/// Takes chunk `coord` out, if it's in, and frees the trees no other needs.
pub fn remove(f: *Forest, coord: Hex, grower: anytype) void {
    const plan = (f.plans.fetchSwapRemove(coord) orelse return).value;
    for (plan.cells) |c| {
        const spot = f.spots.getPtr(c).?;
        spot.chunks -= 1;
        if (spot.chunks > 0) continue;
        switch (spot.state) {
            .planted => |p| {
                p.shape.deinit(f.gpa);
                grower.free(p.shape.bytes);
            },
            .waiting, .bare => {},
        }
        _ = f.spots.swapRemove(c);
    }
    f.gpa.free(plan.cells);
    if (plan.field) |field| f.gpa.destroy(field);
}

/// Tries the next seed for the first tree that chunk `coord` misses.
/// @returns {bool} whether there was one to try; false once all of the
///   chunk's are settled.
pub fn growNext(f: *Forest, coord: Hex, grower: anytype) error{OutOfMemory}!bool {
    const plan = f.plans.getPtr(coord).?;
    const field = plan.field orelse return false;
    while (plan.settled < plan.cells.len) : (plan.settled += 1) {
        const cell = plan.cells[plan.settled];
        const spot = f.spots.getPtr(cell).?;
        const tried = switch (spot.state) {
            .waiting => |n| n,
            .bare, .planted => continue,
        };
        if (tried == f.settings.max_seeds) {
            spot.state = .bare;
            continue;
        }
        const planted = trees.plant(f.settings, field, cell, tried, grower, f.gpa) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            // Only a generator out of step with `TreeShape` gives such bytes.
            error.BadTree => null,
        };
        spot.state = if (planted) |p| .{ .planted = p } else .{ .waiting = tried + 1 };
        return true;
    }
    f.gpa.destroy(field);
    plan.field = null;
    return false;
}

/// Appends the trees that may reach over chunk `coord`, once all are grown
/// (`growNext`): its own first. Their shapes stay the forest's.
/// @returns {usize} how many are its own.
pub fn over(f: *const Forest, coord: Hex, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(trees.Planted)) error{OutOfMemory}!usize {
    const plan = f.plans.get(coord).?;
    std.debug.assert(plan.field == null);
    var own: usize = 0;
    for (plan.cells, 0..) |c, i| switch (f.spots.get(c).?.state) {
        .planted => |p| {
            try out.append(gpa, p);
            own += @intFromBool(i < plan.own);
        },
        .bare => {},
        .waiting => unreachable,
    };
    return own;
}

const testing = std.testing;
const Chunk = @import("Chunk.zig");
const test_data = @import("test_data.zig");
const world = @import("world.zig");

/// `test_data.Grower`, counting the trees it has out.
const Counting = struct {
    out: *usize,

    pub fn grow(c: Counting, choice: trees.Choice) ?[]const u8 {
        c.out.* += 1;
        return (test_data.Grower{}).grow(choice);
    }
    pub fn free(c: Counting, _: []const u8) void {
        c.out.* -= 1;
    }
};

/// Rolling ground round chunk `coord`, the same wherever it's seen from.
fn hills(coord: Hex) CellField {
    var buf: [Hex.rangeCount(CellField.rings)]Hex = undefined;
    var cells: [buf.len]Chunk.Cell = undefined;
    for (coord.toHigherRes(world.chunk_radius).spiral(CellField.rings, &buf), &cells) |h, *c| {
        const q: f32 = @floatFromInt(h.q);
        const r: f32 = @floatFromInt(h.r);
        c.* = .{ .q = h.q, .r = h.r, .height = 15 + 3 * @sin(q * 0.6) + 2 * @cos(r * 0.9), .radius = 1.2 + 0.3 * @sin(q + 2 * r) };
    }
    return CellField.init(coord, std.mem.sliceAsBytes(&cells)) catch unreachable;
}

const thick: trees.Settings = .{ .levels = .{ 0, 0.01 }, .odds = 0.4 };

test "chunks in any order, and one alone, get the same trees; shared ones are grown once" {
    const a: Hex = .zero;
    const b: Hex = .{ .q = 1, .r = 0 };
    var lists: [3]std.ArrayListUnmanaged(trees.Planted) = @splat(.empty);
    defer for (&lists) |*l| l.deinit(testing.allocator);
    var forests: [3]Forest = undefined;
    for (&forests) |*f| f.* = .init(testing.allocator, thick);
    defer for (&forests) |*f| f.deinit(test_data.Grower{});
    for (&forests, [_][]const Hex{ &.{ a, b }, &.{ b, a }, &.{a} }, &lists) |*f, order, *list| {
        for (order) |c| try f.add(c, hills(c));
        for (order) |c| while (try f.growNext(c, test_data.Grower{})) {};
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
    var out: usize = 0;
    const g: Counting = .{ .out = &out };
    var f: Forest = .init(testing.allocator, thick);
    defer f.deinit(g);
    const a: Hex = .zero;
    const b: Hex = .{ .q = 1, .r = 0 };
    try f.add(a, hills(a));
    while (try f.growNext(a, g)) {}
    const alone = out;
    try f.add(b, hills(b));
    while (try f.growNext(b, g)) {}
    try testing.expect(out > alone);
    f.remove(b, g);
    try testing.expectEqual(alone, out);
    try testing.expect(f.has(a) and !f.has(b));
    f.remove(a, g);
    try testing.expectEqual(0, out);
    f.remove(a, g); // not in: nothing happens
}

test "a chunk taken out half grown leaves nothing behind" {
    var out: usize = 0;
    const g: Counting = .{ .out = &out };
    var f: Forest = .init(testing.allocator, thick);
    defer f.deinit(g);
    try f.add(.zero, hills(.zero));
    try testing.expect(try f.growNext(.zero, g));
    f.remove(.zero, g);
    try testing.expectEqual(0, out);
    try testing.expectEqual(0, f.spots.count());
}
