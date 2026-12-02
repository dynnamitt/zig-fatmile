//! What the walker can't walk through: the shrooms, youth and older
//! (infants are walked over, like stones). Each is two upright cylinders,
//! its stem and its cap, kept per chunk. The stream sets a chunk's when its
//! props are placed or a dig clears some, and removes them when it unloads.
//! A shroom stands on its chunk's own cells, its cap over them, so a point's
//! chunk and the 6 round it hold every blocker that can reach it.
const std = @import("std");
const Hex = @import("Hex.zig");
const Shroom = @import("Shroom.zig");
const ground = @import("ground.zig");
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

    /// The stem and the cap of `s`. Circles, not hexagons: the walker is a
    /// point, and an exact hexagon would snag it on corners. The stem's
    /// circle is its mean corner distance, the cap's its apothem.
    /// @param s {Shroom} a youth or older shroom.
    /// @returns {[2]Blocker} its stem, then its cap.
    pub fn ofShroom(s: Shroom) [2]Blocker {
        var stem_r: f32 = 0;
        for (s.stem) |c| stem_r += @sqrt(c.x * c.x + c.z * c.z) / 6;
        const under = s.undersideY();
        return .{
            .{ .x = s.center.x, .z = s.center.z, .r = stem_r, .lo = s.center.y - s.sink, .hi = under },
            .{ .x = s.center.x, .z = s.center.z, .r = s.cap_reach * @cos(std.math.pi / 6.0), .lo = under, .hi = s.topY() },
        };
    }
};

allocator: std.mem.Allocator,
chunk_radius: u32,
hex_size: f32,
/// Chunk coordinate → its blockers.
by_chunk: std.AutoHashMapUnmanaged(Hex, []Blocker) = .empty,

pub fn init(allocator: std.mem.Allocator, chunk_radius: u32, hex_size: f32) Blockers {
    return .{ .allocator = allocator, .chunk_radius = chunk_radius, .hex_size = hex_size };
}

pub fn deinit(b: *Blockers) void {
    var it = b.by_chunk.valueIterator();
    while (it.next()) |list| b.allocator.free(list.*);
    b.by_chunk.deinit(b.allocator);
}

/// Sets chunk `coord`'s blockers to those of `shrooms`, replacing any.
/// @param coord {Hex} the chunk.
/// @param shrooms {[]const Shroom} its shrooms; infants are skipped.
pub fn set(b: *Blockers, coord: Hex, shrooms: []const Shroom) error{OutOfMemory}!void {
    var n: usize = 0;
    for (shrooms) |s| n += @intFromBool(s.age != .infant);
    const list = try b.allocator.alloc(Blocker, 2 * n);
    errdefer b.allocator.free(list);
    var i: usize = 0;
    for (shrooms) |s| if (s.age != .infant) {
        list[i..][0..2].* = Blocker.ofShroom(s);
        i += 2;
    };
    try b.by_chunk.ensureUnusedCapacity(b.allocator, 1);
    b.remove(coord);
    b.by_chunk.putAssumeCapacity(coord, list);
}

/// Drops chunk `coord`'s blockers, if it has any.
pub fn remove(b: *Blockers, coord: Hex) void {
    const kv = b.by_chunk.fetchRemove(coord) orelse return;
    b.allocator.free(kv.value);
}

/// Moves `pos` by `dx`, `dz` under the ground rule (`ground.walk`), then
/// pushes it out of every blocker its height meets, grown by its body,
/// along the circle's normal, so a walk into a shroom slides round it. A push the ground
/// refuses (no ground, or too steep from `pos`) leaves the walker at `pos`.
/// @param g {ground.Ground} the ground walked on.
/// @param pos {Vec3} the feet, on the ground, outside every blocker.
/// @param dx {f32} the move along x, m.
/// @param dz {f32} the move along z, m.
/// @param max_climb {f32} the steepest climb, rise over run.
/// @param head {f32} the head's height above the feet, m.
/// @param body {f32} the body's radius round the feet, m.
/// @returns {Vec3} the feet after the move, on the ground.
pub fn walk(b: *const Blockers, g: ground.Ground, pos: Vec3, dx: f32, dz: f32, max_climb: f32, head: f32, body: f32) Vec3 {
    const moved = ground.walk(g, pos, dx, dz, max_climb);
    var x = moved.x;
    var z = moved.z;
    const home = Hex.fromWorld(pos.x, pos.z, b.hex_size).toLowerRes(b.chunk_radius);
    const chunks = [_]Hex{home} ++ home.neighbors();
    for (0..passes) |_| for (chunks) |c| for (b.by_chunk.get(c) orelse &.{}) |bl| {
        if (!bl.spans(pos.y, head)) continue;
        const ox = x - bl.x;
        const oz = z - bl.z;
        const d = @sqrt(ox * ox + oz * oz);
        const r = bl.r + body;
        if (d >= r) continue;
        // Dead centre has no normal: push back towards where it came from.
        const n: [2]f32 = if (d > 1e-6) .{ ox / d, oz / d } else unit(pos.x - bl.x, pos.z - bl.z);
        x = bl.x + n[0] * r;
        z = bl.z + n[1] * r;
    };
    if (x == moved.x and z == moved.z) return moved;
    const y = g.heightAt(x, z) orelse return pos;
    const run = @sqrt((x - pos.x) * (x - pos.x) + (z - pos.z) * (z - pos.z));
    return if (ground.stepAllowed(pos.y, y, run, max_climb)) .{ .x = x, .y = y, .z = z } else pos;
}

fn unit(x: f32, z: f32) [2]f32 {
    const d = @sqrt(x * x + z * z);
    return if (d > 1e-6) .{ x / d, z / d } else .{ 1, 0 };
}

const testing = std.testing;
const world = @import("world.zig");

const Flat = struct {
    pub fn heightAt(_: *const Flat, _: f32, _: f32) ?f32 {
        return 0;
    }
};
const flat: ground.Ground = .of(Flat, &.{});

/// A shroom at `x`, `z` on level ground with a regular stem of reach `stem`.
fn testShroom(age: @import("Species.zig").Age, x: f32, z: f32, stem: f32, cap: f32, underside: f32, top: f32) Shroom {
    var outline: [6]Vec3 = undefined;
    for (&outline, 0..) |*c, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i));
        c.* = .{ .x = stem * @cos(a), .y = 0, .z = -stem * @sin(a) };
    }
    return .{ .species = .steinsopp, .age = age, .cell = .zero, .part = 0, .center = .{ .x = x, .y = 0, .z = z }, .stem = outline, .stem_reach = stem, .cap_reach = cap, .cap_turn = 0, .underside = underside, .top = top, .sink = 0, .shade = 1, .tone = 1 };
}

fn testBlockers(shrooms: []const Shroom) !Blockers {
    var b: Blockers = .init(testing.allocator, world.chunk_radius, world.hex_size);
    errdefer b.deinit();
    try b.set(.zero, shrooms);
    return b;
}

/// Walks `steps` steps of `d` from `from` with head `head` and the player's body.
fn walkFrom(b: *const Blockers, from: Vec3, d: [2]f32, steps: usize, head: f32) Vec3 {
    var p = from;
    for (0..steps) |_| p = b.walk(flat, p, d[0], d[1], 1, head, ground.body_radius);
    return p;
}

const step = 0.075; // 4.5 m/s at 1/60 s

test "ofShroom: stem by mean corner distance, cap by apothem, each over its own heights" {
    const bl = Blocker.ofShroom(testShroom(.adult, 1, 2, 0.4, 1.2, 1.2, 1.6));
    try testing.expectApproxEqAbs(0.4, bl[0].r, 1e-5);
    try testing.expectApproxEqAbs(1.2 * @sqrt(3.0) / 2.0, bl[1].r, 1e-5);
    try testing.expect(bl[0].spans(0, ground.head_height));
    try testing.expect(bl[1].spans(0, ground.head_height)); // head 1.85 > underside 1.2
    try testing.expect(!bl[1].spans(0, ground.crouch_head_height));
    try testing.expect(!bl[1].spans(1.7, 1)); // feet above the cap's top
}

test "set skips infants and replaces a chunk's blockers" {
    var b = try testBlockers(&.{ testShroom(.infant, 0, 0, 0.05, 0.06, 0.1, 0.15), testShroom(.youth, 0, 0, 0.2, 0.3, 0.4, 0.6) });
    defer b.deinit();
    try testing.expectEqual(2, b.by_chunk.get(.zero).?.len);
    try b.set(.zero, &.{});
    try testing.expectEqual(0, b.by_chunk.get(.zero).?.len);
    b.remove(.zero);
    try testing.expectEqual(null, b.by_chunk.get(.zero));
}

test "walking into a youth stops the body at its cap" {
    var b = try testBlockers(&.{testShroom(.youth, 0, 0, 0.2, 0.4, 0.5, 0.8)});
    defer b.deinit();
    const p = walkFrom(&b, .{ .x = -3, .y = 0, .z = 0 }, .{ step, 0 }, 100, ground.head_height);
    try testing.expectApproxEqAbs(-0.4 * @sqrt(3.0) / 2.0 - ground.body_radius, p.x, 1e-4);
}

test "walking diagonally into a stem slides round it" {
    var b = try testBlockers(&.{testShroom(.ancient, 0, 0, 1, 4, 3, 4.5)});
    defer b.deinit();
    // Aimed just off centre: pushed out sideways, it gets round and past.
    const p = walkFrom(&b, .{ .x = -3, .y = 0, .z = 0.1 }, .{ step, 0 }, 120, ground.head_height);
    try testing.expect(p.x > 3);
    for (0..120) |i| {
        const q = walkFrom(&b, .{ .x = -3, .y = 0, .z = 0.1 }, .{ step, 0 }, i, ground.head_height);
        try testing.expect(@sqrt(q.x * q.x + q.z * q.z) >= 1 + ground.body_radius - 1e-4);
    }
}

test "under an ancient's cap only the stem blocks; an adult's cap blocks a standing head, not a crouch" {
    var b = try testBlockers(&.{ testShroom(.ancient, 0, 0, 1, 4, 3, 4.5), testShroom(.adult, 0, 20, 0.5, 1.2, 1.2, 1.6) });
    defer b.deinit();
    const under = walkFrom(&b, .{ .x = -6, .y = 0, .z = 0 }, .{ step, 0 }, 40, ground.head_height);
    try testing.expectApproxEqAbs(-3, under.x, 1e-4); // 3 m under the cap, not stopped
    const standing = walkFrom(&b, .{ .x = -3, .y = 0, .z = 20 }, .{ step, 0 }, 40, ground.head_height);
    try testing.expectApproxEqAbs(-1.2 * @sqrt(3.0) / 2.0 - ground.body_radius, standing.x, 1e-4);
    const crouched = walkFrom(&b, .{ .x = -3, .y = 0, .z = 20 }, .{ step, 0 }, 40, ground.crouch_head_height);
    try testing.expectApproxEqAbs(-0.5 - ground.body_radius, crouched.x, 1e-4); // on to the stem
}

test "a neighbour chunk's blockers count" {
    var b: Blockers = .init(testing.allocator, world.chunk_radius, world.hex_size);
    defer b.deinit();
    const home = Hex.fromWorld(0, 0, world.hex_size).toLowerRes(world.chunk_radius);
    try b.set(home.neighbors()[0], &.{testShroom(.youth, 1, 0, 0.2, 0.4, 0.5, 0.8)});
    const p = walkFrom(&b, .{ .x = 0, .y = 0, .z = 0 }, .{ step, 0 }, 20, ground.head_height);
    try testing.expect(p.x < 1);
}
