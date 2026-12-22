//! What the walker can't walk through: the trees' trunks (`setTrees`; their
//! branches hang above its head), and the shrooms, youth and older
//! (infants are walked over, like stones), kept per chunk. The stream sets
//! a chunk's when its props are placed or a dig clears some, and removes
//! them when it unloads. `ground.walk` pushes each move out of them
//! (`pushOut`). A shroom stands on its chunk's own cells, its cap over
//! them, so a point's chunk and the 6 round it hold every one that can
//! reach it.
const std = @import("std");
const Hex = @import("Hex.zig");
const Shroom = @import("Shroom.zig");
const Tree = @import("Tree.zig");
const ground = @import("ground.zig");
const world = @import("world.zig");
const Vec3 = @import("vec.zig").Vec3;
const Blockers = @This();

/// Push-out passes per move, so a walker wedged between touching circles
/// ends up outside both.
const passes = 3;

/// An upright cylinder: a circle seen from above, from height `lo` up to `hi`.
pub const Blocker = struct {
    x: f32,
    z: f32,
    r: f32,
    lo: f32,
    hi: f32,

    /// Whether a walker with feet at `y` and its head `head` above them
    /// meets the cylinder's height.
    pub fn spans(b: Blocker, y: f32, head: f32) bool {
        return y < b.hi and y + head > b.lo;
    }

    /// Point `p` (x, z) pushed out of the cylinder, grown by
    /// `ground.body_radius`; null if the walker doesn't meet it there.
    fn pushedOut(b: Blocker, p: [2]f32, feet: f32, head: f32) ?[2]f32 {
        if (!b.spans(feet, head)) return null;
        const r = b.r + ground.body_radius;
        const ox = p[0] - b.x;
        const oz = p[1] - b.z;
        const d = std.math.hypot(ox, oz);
        if (d >= r) return null;
        // Dead centre has no normal: any way out will do.
        const n: [2]f32 = if (d > 1e-6) .{ ox / d, oz / d } else .{ 1, 0 };
        return .{ b.x + n[0] * r, b.z + n[1] * r };
    }

    /// The stem and the cap of `s`. Circles, not hexagons: an exact
    /// hexagon would snag the walker on corners. The stem's circle is its
    /// reach, the cap's its apothem.
    /// @param s {Shroom} any age; only youth and older block the walker (`set`).
    /// @returns {[2]Blocker} its stem, then its cap.
    pub fn ofShroom(s: Shroom) [2]Blocker {
        const under = s.undersideY();
        return .{
            .{ .x = s.center.x, .z = s.center.z, .r = s.stem_reach, .lo = s.center.y - s.sink, .hi = under },
            .{ .x = s.center.x, .z = s.center.z, .r = s.cap_reach * @cos(std.math.pi / 6.0), .lo = under, .hi = s.topY() },
        };
    }

    /// How far along a ray it is first met: where the ray is both within
    /// the circle and between `lo` and `hi`.
    /// @param origin {Vec3} where the ray starts.
    /// @param dir {Vec3} its direction, unit length.
    /// @returns {?f32} the distance, 0 if `origin` is inside, or null if
    ///   the ray misses it.
    pub fn hitAlong(b: Blocker, origin: Vec3, dir: Vec3) ?f32 {
        const inf = std.math.inf(f32);
        // Within the circle seen from above: between the roots of
        // |o + t d|² = r² (a ray that is straight up or down is in or out).
        const ox = origin.x - b.x;
        const oz = origin.z - b.z;
        const a = dir.x * dir.x + dir.z * dir.z;
        const half_b = ox * dir.x + oz * dir.z;
        const c = ox * ox + oz * oz - b.r * b.r;
        var in: [2]f32 = .{ -inf, inf };
        if (a < 1e-12) {
            if (c > 0) return null;
        } else {
            const disc = half_b * half_b - a * c;
            if (disc < 0) return null;
            in = .{ (-half_b - @sqrt(disc)) / a, (-half_b + @sqrt(disc)) / a };
        }
        // Between lo and hi.
        if (@abs(dir.y) < 1e-12) {
            if (origin.y < b.lo or origin.y > b.hi) return null;
        } else {
            const t_lo = (b.lo - origin.y) / dir.y;
            const t_hi = (b.hi - origin.y) / dir.y;
            in = .{ @max(in[0], @min(t_lo, t_hi)), @min(in[1], @max(t_lo, t_hi)) };
        }
        if (in[0] > in[1] or in[1] < 0) return null;
        return @max(in[0], 0);
    }
};

allocator: std.mem.Allocator,
/// Chunk coordinate → its youth and older shrooms.
by_chunk: std.AutoHashMapUnmanaged(Hex, []Shroom) = .empty,
/// Chunk coordinate → the trees on its cells.
trees: std.AutoHashMapUnmanaged(Hex, []Tree) = .empty,

pub fn init(allocator: std.mem.Allocator) Blockers {
    return .{ .allocator = allocator };
}

pub fn deinit(b: *Blockers) void {
    var it = b.by_chunk.valueIterator();
    while (it.next()) |list| b.allocator.free(list.*);
    b.by_chunk.deinit(b.allocator);
    var tree_it = b.trees.valueIterator();
    while (tree_it.next()) |list| b.allocator.free(list.*);
    b.trees.deinit(b.allocator);
}

/// Sets chunk `coord`'s blockers to `shrooms`, replacing any.
/// @param coord {Hex} the chunk.
/// @param shrooms {[]const Shroom} its shrooms; infants are skipped.
pub fn set(b: *Blockers, coord: Hex, shrooms: []const Shroom) error{OutOfMemory}!void {
    var n: usize = 0;
    for (shrooms) |s| n += @intFromBool(s.age != .infant);
    const list = try b.allocator.alloc(Shroom, n);
    errdefer b.allocator.free(list);
    var i: usize = 0;
    for (shrooms) |s| if (s.age != .infant) {
        list[i] = s;
        i += 1;
    };
    if (try b.by_chunk.fetchPut(b.allocator, coord, list)) |old| b.allocator.free(old.value);
}

/// Sets the trees on chunk `coord`'s own cells, replacing any.
pub fn setTrees(b: *Blockers, coord: Hex, trees: []const Tree) error{OutOfMemory}!void {
    const list = try b.allocator.dupe(Tree, trees);
    errdefer b.allocator.free(list);
    if (try b.trees.fetchPut(b.allocator, coord, list)) |old| b.allocator.free(old.value);
}

/// The tree on `cell`, if it has one.
pub fn treeOn(b: *const Blockers, cell: Hex) ?Tree {
    for (b.trees.get(cell.toLowerRes(world.chunk_radius)) orelse return null) |t| if (t.cell.eql(cell)) return t;
    return null;
}

/// How far along a ray it first meets a trunk near its start, or null.
/// @param origin {Vec3} where the ray starts; it is to be short of a chunk's width.
/// @param dir {Vec3} its direction, unit length.
pub fn trunkAlong(b: *const Blockers, origin: Vec3, dir: Vec3) ?f32 {
    var first: ?f32 = null;
    for (near(Tree, &b.trees, origin.x, origin.z)) |list| for (list) |t| {
        const d = t.blocker().hitAlong(origin, dir) orelse continue;
        first = @min(first orelse d, d);
    };
    return first;
}

/// Drops chunk `coord`'s blockers, if it has any.
pub fn remove(b: *Blockers, coord: Hex) void {
    if (b.trees.fetchRemove(coord)) |kv| b.allocator.free(kv.value);
    const kv = b.by_chunk.fetchRemove(coord) orelse return;
    b.allocator.free(kv.value);
}

/// World point `x`, `z` pushed out of every blocker a walker with feet at
/// `feet` and its head `head` above them meets, each grown by
/// `ground.body_radius`, along the circle's normal.
/// @param x {f32} the point's x.
/// @param z {f32} the point's z.
/// @param feet {f32} the walker's feet, world y.
/// @param head {f32} the head's height above the feet, m.
/// @returns {[2]f32} the point's x and z, outside them.
pub fn pushOut(b: *const Blockers, x: f32, z: f32, feet: f32, head: f32) [2]f32 {
    const shrooms = near(Shroom, &b.by_chunk, x, z);
    const trees = near(Tree, &b.trees, x, z);
    var p: [2]f32 = .{ x, z };
    for (0..passes) |_| {
        var pushed = false;
        for (shrooms) |list| for (list) |s| for (Blocker.ofShroom(s)) |bl| {
            p = bl.pushedOut(p, feet, head) orelse continue;
            pushed = true;
        };
        for (trees) |list| for (list) |t| {
            p = t.blocker().pushedOut(p, feet, head) orelse continue;
            pushed = true;
        };
        if (!pushed) break;
    }
    return p;
}

/// The lists in `by_chunk` of the chunk holding world point `x`, `z` and of
/// the 6 round it.
fn near(comptime T: type, by_chunk: *const std.AutoHashMapUnmanaged(Hex, []T), x: f32, z: f32) [7][]const T {
    const home = Hex.fromWorld(x, z, world.hex_size).toLowerRes(world.chunk_radius);
    var lists: [7][]const T = undefined;
    for (&lists, [_]Hex{home} ++ home.neighbors()) |*l, c| l.* = by_chunk.get(c) orelse &.{};
    return lists;
}

const testing = std.testing;

const Flat = struct {
    pub fn heightAt(_: *const Flat, _: f32, _: f32) ?f32 {
        return 0;
    }
};
const flat: ground.Ground = .of(Flat, &.{});

fn testBlockers(shrooms: []const Shroom) !Blockers {
    var b: Blockers = .init(testing.allocator);
    errdefer b.deinit();
    try b.set(.zero, shrooms);
    return b;
}

/// Walks `steps` steps of `d` from `from` with head `head`.
fn walkFrom(b: *const Blockers, from: Vec3, d: [2]f32, steps: usize, head: f32) Vec3 {
    var p = from;
    for (0..steps) |_| p = ground.walk(flat, p, d[0], d[1], 1, b, head);
    return p;
}

const step = 0.075; // 4.5 m/s at 1/60 s
const apothem = @sqrt(3.0) / 2.0;

test "ofShroom: stem by reach, cap by apothem, each over its own heights" {
    const bl = Blocker.ofShroom(Shroom.forTest(.adult, 1, 2, 0.4, 1.2, 1.2, 1.6));
    try testing.expectApproxEqAbs(0.4, bl[0].r, 1e-5);
    try testing.expectApproxEqAbs(1.2 * apothem, bl[1].r, 1e-5);
    try testing.expect(bl[0].spans(0, ground.head_height));
    try testing.expect(bl[1].spans(0, ground.head_height)); // head 1.85 > underside 1.2
    try testing.expect(!bl[1].spans(0, ground.crouch_head_height));
    try testing.expect(!bl[1].spans(1.7, 1)); // feet above the cap's top
}

test "set skips infants and replaces a chunk's blockers" {
    var b = try testBlockers(&.{ Shroom.forTest(.infant, 0, 0, 0.05, 0.06, 0.1, 0.15), Shroom.forTest(.youth, 0, 0, 0.2, 0.3, 0.4, 0.6) });
    defer b.deinit();
    try testing.expectEqual(1, b.by_chunk.get(.zero).?.len);
    try b.set(.zero, &.{});
    try testing.expectEqual(0, b.by_chunk.get(.zero).?.len);
    b.remove(.zero);
    try testing.expectEqual(null, b.by_chunk.get(.zero));
}

test "walking into a youth stops the body at its cap" {
    var b = try testBlockers(&.{Shroom.forTest(.youth, 0, 0, 0.2, 0.4, 0.5, 0.8)});
    defer b.deinit();
    const p = walkFrom(&b, .{ .x = -3, .y = 0, .z = 0 }, .{ step, 0 }, 100, ground.head_height);
    try testing.expectApproxEqAbs(-0.4 * apothem - ground.body_radius, p.x, 1e-4);
}

test "walking diagonally into a stem slides round it" {
    var b = try testBlockers(&.{Shroom.forTest(.ancient, 0, 0, 1, 4, 3, 4.5)});
    defer b.deinit();
    // Aimed just off centre: pushed out sideways, it gets round and past.
    var p: Vec3 = .{ .x = -3, .y = 0, .z = 0.1 };
    for (0..120) |_| {
        p = ground.walk(flat, p, step, 0, 1, &b, ground.head_height);
        try testing.expect(std.math.hypot(p.x, p.z) >= 1 + ground.body_radius - 1e-4);
    }
    try testing.expect(p.x > 3);
}

test "under an ancient's cap only the stem blocks; an adult's cap blocks a standing head, not a crouch" {
    var b = try testBlockers(&.{ Shroom.forTest(.ancient, 0, 0, 1, 4, 3, 4.5), Shroom.forTest(.adult, 0, 20, 0.5, 1.2, 1.2, 1.6) });
    defer b.deinit();
    const under = walkFrom(&b, .{ .x = -6, .y = 0, .z = 0 }, .{ step, 0 }, 40, ground.head_height);
    try testing.expectApproxEqAbs(-3, under.x, 1e-4); // 3 m under the cap, not stopped
    const standing = walkFrom(&b, .{ .x = -3, .y = 0, .z = 20 }, .{ step, 0 }, 40, ground.head_height);
    try testing.expectApproxEqAbs(-1.2 * apothem - ground.body_radius, standing.x, 1e-4);
    const crouched = walkFrom(&b, .{ .x = -3, .y = 0, .z = 20 }, .{ step, 0 }, 40, ground.crouch_head_height);
    try testing.expectApproxEqAbs(-0.5 - ground.body_radius, crouched.x, 1e-4); // on to the stem
}

test "a trunk stops the walker and the aim ray; its chunk's removal lets both through" {
    var b: Blockers = .init(testing.allocator);
    defer b.deinit();
    const t: Tree = .forTest(0, 0, 1.2);
    try b.setTrees(.zero, &.{t});
    const from: Vec3 = .{ .x = -4, .y = 0, .z = 0 };
    try testing.expectApproxEqAbs(-1.2 - ground.body_radius, walkFrom(&b, from, .{ step, 0 }, 100, ground.head_height).x, 1e-4);
    const eye = from.add(.{ .x = 0, .y = ground.eye_height, .z = 0 });
    try testing.expectApproxEqAbs(2.8, b.trunkAlong(eye, .{ .x = 1, .y = 0, .z = 0 }).?, 1e-5);
    try testing.expectEqual(null, b.trunkAlong(eye, .{ .x = -1, .y = 0, .z = 0 }));
    try testing.expectEqual(t, b.treeOn(.zero).?);
    try testing.expectEqual(null, b.treeOn(.{ .q = 1, .r = 0 }));
    b.remove(.zero);
    try testing.expect(walkFrom(&b, from, .{ step, 0 }, 100, ground.head_height).x > 1);
}

test "a neighbour chunk's blockers count" {
    var b: Blockers = .init(testing.allocator);
    defer b.deinit();
    const home = Hex.fromWorld(0, 0, world.hex_size).toLowerRes(world.chunk_radius);
    try b.set(home.neighbors()[0], &.{Shroom.forTest(.youth, 1, 0, 0.2, 0.4, 0.5, 0.8)});
    const p = walkFrom(&b, .{ .x = 0, .y = 0, .z = 0 }, .{ step, 0 }, 20, ground.head_height);
    try testing.expect(p.x < 1);
}

test "a shroom that appears round the walker pushes it out without a move" {
    var b = try testBlockers(&.{Shroom.forTest(.youth, 0, 0, 0.2, 0.4, 0.5, 0.8)});
    defer b.deinit();
    const p = ground.walk(flat, .{ .x = 0.1, .y = 0, .z = 0 }, 0, 0, 1, &b, ground.head_height);
    try testing.expectApproxEqAbs(0.4 * apothem + ground.body_radius, p.x, 1e-4);
}

test "hitAlong: the side, the underside from below, inside, and misses" {
    const cap: Blocker = .{ .x = 0, .z = 0, .r = 2, .lo = 3, .hi = 4 };
    const up = Vec3.up;
    const level: Vec3 = .{ .x = 1, .y = 0, .z = 0 };
    try testing.expectApproxEqAbs(3, cap.hitAlong(.{ .x = -5, .y = 3.5, .z = 0 }, level).?, 1e-5); // its side
    try testing.expectApproxEqAbs(1.3, cap.hitAlong(.{ .x = 0.5, .y = 1.7, .z = 0 }, up).?, 1e-5); // its underside, looking up
    try testing.expectEqual(0, cap.hitAlong(.{ .x = 0, .y = 3.5, .z = 0 }, level).?); // inside
    try testing.expectEqual(null, cap.hitAlong(.{ .x = -5, .y = 1.7, .z = 0 }, level)); // under it
    try testing.expectEqual(null, cap.hitAlong(.{ .x = -5, .y = 3.5, .z = 3 }, level)); // beside it
    try testing.expectEqual(null, cap.hitAlong(.{ .x = 5, .y = 3.5, .z = 0 }, level)); // behind
    try testing.expectEqual(null, cap.hitAlong(.{ .x = 3, .y = 0, .z = 0 }, up)); // straight up, outside
}
