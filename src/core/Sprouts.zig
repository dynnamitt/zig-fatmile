//! One chunk's young plants (`Plant`) and their shapes, grown a seed at a
//! time: the caller spreads that over frames as it likes, which changes no
//! plant. `ready` once all are grown; those whose seeds all gave nothing are
//! left out by then.
const std = @import("std");
const Brush = @import("Brush.zig");
const Hex = @import("Hex.zig");
const Plant = @import("Plant.zig");
const Terrain = @import("Terrain.zig");
const TreeShape = @import("TreeShape.zig");
const trees = @import("trees.zig");
const undergrowth = @import("undergrowth.zig");
const Sprouts = @This();

/// The plants to grow, all of them after `grown.len` still to come.
plants: std.ArrayListUnmanaged(Plant) = .empty,
/// The first ones' shapes, in the generator's own bytes.
grown: std.ArrayListUnmanaged(trees.Planted) = .empty,
/// Seeds tried for the next plant.
tried: u32 = 0,

/// @param plants {[]const Plant} copied.
pub fn init(gpa: std.mem.Allocator, plants: []const Plant) error{OutOfMemory}!Sprouts {
    var s: Sprouts = .{};
    errdefer s.plants.deinit(gpa);
    try s.plants.appendSlice(gpa, plants);
    try s.grown.ensureTotalCapacityPrecise(gpa, plants.len);
    return s;
}

/// @param grower {anytype} the one that grew them.
pub fn deinit(s: *Sprouts, gpa: std.mem.Allocator, grower: anytype) void {
    for (s.grown.items) |p| grower.free(p.shape.bytes);
    s.grown.deinit(gpa);
    s.plants.deinit(gpa);
    s.* = .{};
}

pub fn ready(s: *const Sprouts) bool {
    return s.grown.items.len == s.plants.items.len;
}

/// Tries the next seed for the first plant not grown yet; does nothing if
/// they're `ready`.
/// @param grower {anytype} grows the plant (`trees.plant`).
/// @returns {error.BadTree} if the generator's bytes make no sense; the plant is
///   then left out.
pub fn growNext(s: *Sprouts, grower: anytype) error{BadTree}!void {
    if (s.ready()) return;
    const i = s.grown.items.len;
    const p = s.plants.items[i];
    const bytes = grower.grow(p.species, p.seed +% s.tried, .{}) orelse {
        s.tried += 1;
        if (s.tried == undergrowth.max_seeds) s.skip();
        return;
    };
    const shape = TreeShape.read(bytes) catch |err| {
        grower.free(bytes);
        s.skip();
        return err;
    };
    const kind = undergrowth.kindOf(p.species);
    s.grown.appendAssumeCapacity(.{ .tree = p.standing(shape, kind.buried), .shape = shape, .size = undergrowth.cull_size * p.height });
    s.tried = 0;
}

/// Appends the grown ones seen from above, for `Brush.set`.
pub fn circles(s: *const Sprouts, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Brush.Circle)) error{OutOfMemory}!void {
    for (s.grown.items) |g| try out.append(gpa, .{ .x = g.tree.base.x, .z = g.tree.base.z, .r = g.shape.reach * g.tree.radius });
}

/// Leaves out the next plant.
fn skip(s: *Sprouts) void {
    _ = s.plants.orderedRemove(s.grown.items.len);
    s.tried = 0;
}

/// Takes out the plants that a dig of `cell` clears (`undergrowth.clearedBy`).
/// @returns {bool} whether a grown one was among them.
pub fn clear(s: *Sprouts, terrain: *const Terrain, cell: Hex, grower: anytype) bool {
    var any = false;
    var i = s.plants.items.len;
    while (i > 0) {
        i -= 1;
        if (!undergrowth.clearedBy(terrain, cell, s.plants.items[i])) continue;
        _ = s.plants.orderedRemove(i);
        if (i < s.grown.items.len) {
            grower.free(s.grown.orderedRemove(i).shape.bytes);
            any = true;
        } else if (i == s.grown.items.len) s.tried = 0;
    }
    return any;
}

const testing = std.testing;
const Chunk = @import("Chunk.zig");
const test_data = @import("test_data.zig");
const world = @import("world.zig");

/// A plant of `species` on the top of `cell`.
fn plantOn(species: TreeShape.Species, cell: Hex) Plant {
    const xz = cell.toWorld(world.hex_size);
    return .{ .species = species, .seed = 5, .cell = cell, .part = 0, .at = .{ .x = xz[0], .y = 7, .z = xz[1] }, .slope = 0.5, .height = 1.5, .turn = 2, .shade = 1 };
}

/// `test_data.Grower`, but for one species none of whose seeds grow, that
/// counts what it handed out.
const Counting = struct {
    out: *usize,
    barren: TreeShape.Species,
    pub fn grow(g: Counting, species: TreeShape.Species, seed: u32, pose: TreeShape.Pose) ?[]const u8 {
        if (species == g.barren) return null;
        g.out.* += 1;
        return (test_data.Grower{}).grow(species, seed, pose);
    }
    pub fn free(g: Counting, _: []const u8) void {
        g.out.* -= 1;
    }
};

test "every plant grows to its height out of the ground, one without a seed is left out, a dig clears" {
    var terrain: Terrain = .init(testing.allocator, world.chunk_radius, world.hex_size);
    defer terrain.deinit();
    try terrain.insert(try Chunk.parse(test_data.chunk_bytes));
    var plants: [undergrowth.kinds.len]Plant = undefined;
    for (&plants, 0..) |*p, i| p.* = plantOn(@fromBackingInt(@intCast(TreeShape.Species.first_young + i)), .{ .q = @as(i32, @intCast(i / 2)) - 2, .r = 1 });
    var held: usize = 0;
    const grower: Counting = .{ .out = &held, .barren = .whip };
    var s: Sprouts = try .init(testing.allocator, &plants);
    var steps: usize = 0;
    while (!s.ready()) : (steps += 1) try s.growNext(grower);
    try testing.expectEqual(plants.len - 1 + undergrowth.max_seeds, steps);
    try testing.expectEqual(plants.len - 1, s.grown.items.len);
    for (s.plants.items, s.grown.items) |p, g| {
        try testing.expectEqual(p.species, g.shape.species);
        // Its foot is under ground, its top about as high as it drew.
        try testing.expect(g.tree.base.y < p.at.y);
        // Upright, though the ground slopes: its tip is right over its foot.
        const tip = g.tree.toWorld(.{ .x = 0, .y = g.shape.height, .z = 0 });
        try testing.expectEqual([2]f32{ p.at.x, p.at.z }, [2]f32{ tip.x, tip.z });
        const top = g.tree.base.y + g.shape.height * g.tree.radius;
        try testing.expectApproxEqAbs(p.at.y + p.height, top, 0.5 * g.tree.radius + 1e-3);
        try testing.expect(g.shape.reach * g.tree.radius < 1.6 * p.reach());
    }
    const before = held;
    try testing.expect(s.clear(&terrain, plants[0].cell, grower));
    try testing.expect(held < before and held == s.grown.items.len and s.ready());
    try testing.expect(!s.clear(&terrain, plants[0].cell, grower));
    s.deinit(testing.allocator, grower);
    try testing.expectEqual(0, held);
}
