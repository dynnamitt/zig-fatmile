//! Which biome each cell of a world lies in. A biome is the ground's hue
//! (`palette.ground`) and what its props are like and how many (`Traits`): it
//! changes neither the terrain nor a cell's height.
//!
//! Worley noise: every cell of a coarse square grid holds one jittered point,
//! and a cell of the world takes the biome of the nearest one, which that
//! point drew. The cell's centre is first moved a little by two noises, which
//! bends the borders. The game's own: apicult never sees it.
//!
//! A cell's biome depends on the seed and its coordinate alone, so every
//! chunk that draws it agrees, and no dig changes it.
const std = @import("std");
const Fbm = @import("Fbm.zig");
const Hex = @import("Hex.zig");
const Rng = @import("geom").Rng;
const Vec3 = @import("geom").Vec3;
const world = @import("world.zig");
const Biomes = @This();

pub const Biome = enum { blue, purple, red, yellow, cyan };

/// The grid's step in metres: about how wide a biome is. Neighbouring points
/// may draw the same one.
const spacing: f32 = 400;
/// How far a point strays from its grid cell's centre along x and z, either
/// way, in grid steps.
const jitter: f32 = 0.25;
/// The most the borders bend, in metres, and about how long a bend is.
const warp: f32 = 30;
const warp_scale: f32 = 100;
/// One: more would only fray the borders by a cell here and there.
const warp_octaves: u32 = 1;

comptime {
    // The 3×3 grid cells round a place always hold the point nearest it: its
    // own grid cell's is at most (0.5 + jitter)·√2 off, and one two grid
    // cells away at least 1.5 - jitter.
    std.debug.assert((0.5 + jitter) * std.math.sqrt2 < 1.5 - jitter);
}

seed: u32 = world.biome_seed,

/// The biome of `cell`.
pub fn at(b: Biomes, cell: Hex) Biome {
    const x, const z = cell.toWorld(world.hex_size);
    const bend_x: Fbm = .{ .seed = b.seed, .octaves = warp_octaves, .scale = warp_scale };
    const bend_z: Fbm = .{ .seed = b.seed +% warp_octaves, .octaves = warp_octaves, .scale = warp_scale };
    return b.nearest((x + warp * bend_x.sample(x, z)) / spacing, (z + warp * bend_z.sample(x, z)) / spacing);
}

/// What the point nearest `x`, `z` (in grid steps) drew.
fn nearest(b: Biomes, x: f32, z: f32) Biome {
    const own: Hex = .{ .q = @intFromFloat(@floor(x)), .r = @intFromFloat(@floor(z)) };
    const all = std.enums.values(Biome);
    var best: Biome = undefined;
    var best_d = std.math.inf(f32);
    for (0..9) |i| {
        // A grid cell, not a hex: only its two integers are used.
        const g = own.add(.{ .q = @as(i32, @intCast(i % 3)) - 1, .r = @as(i32, @intCast(i / 3)) - 1 });
        var rng: Rng = .init(b.seed, g.key(), 0);
        const dx = @as(f32, @floatFromInt(g.q)) + 0.5 + rng.range(.{ -jitter, jitter }) - x;
        const dz = @as(f32, @floatFromInt(g.r)) + 0.5 + rng.range(.{ -jitter, jitter }) - z;
        const d = dx * dx + dz * dz;
        if (d < best_d) {
            best_d = d;
            best = all[rng.index(all.len)];
        }
    }
    return best;
}

/// The cell whose biome colours a piece of ground with these `corners`: the
/// first, in `Hex.order`, of those they lie in. A face's is its own cell. The
/// same whichever chunk draws the piece and however it's wound.
/// @param corners {[]const Vec3} its corners, at least one.
pub fn cellOf(corners: []const Vec3) Hex {
    var first: Hex = .fromWorld(corners[0].x, corners[0].z, world.hex_size);
    for (corners[1..]) |v| {
        const c: Hex = .fromWorld(v.x, v.z, world.hex_size);
        if (c.order(first) == .lt) first = c;
    }
    return first;
}

/// The biome of part `index` (`Part.of`) of `cell`.
pub fn ofPart(b: Biomes, cell: Hex, index: u8) Biome {
    return b.at(cellOfPart(cell, index));
}

/// `cellOf` a part's corners, without them. apicult's `tri_sequence` fixes
/// which neighbours a part touches; only two gap quads touch one that comes
/// before their own cell.
fn cellOfPart(cell: Hex, index: u8) Hex {
    return switch (index) {
        2 => cell.add(.{ .q = -1, .r = 1 }),
        3 => cell.add(.{ .q = 0, .r = -1 }),
        else => cell,
    };
}

const testing = std.testing;
const Chunk = @import("Chunk.zig");
const Part = @import("Part.zig");
const test_data = @import("test_data.zig");

test "the same seed and cell give the same biome; another seed another map" {
    const a: Biomes = .{};
    const b: Biomes = .{ .seed = a.seed + 1 };
    var differ: usize = 0;
    for (0..400) |i| {
        const cell: Hex = .{ .q = @as(i32, @intCast(i)) * 37 - 7000, .r = @as(i32, @intCast(i % 20)) * 71 - 600 };
        try testing.expectEqual(a.at(cell), a.at(cell));
        differ += @intFromBool(a.at(cell) != b.at(cell));
    }
    try testing.expect(differ > 200);
}

test "each biome covers at least a tenth of the world" {
    for ([_]u32{ world.biome_seed, 1, 0xFFFF_FFFF }) |seed| {
        const b: Biomes = .{ .seed = seed };
        var counts = std.enums.EnumArray(Biome, usize).initFill(0);
        const n = 100; // of 50 cells, about 340 m, each
        for (0..n) |i| for (0..n) |j| {
            counts.getPtr(b.at(.{ .q = (@as(i32, @intCast(i)) - n / 2) * 50, .r = (@as(i32, @intCast(j)) - n / 2) * 50 })).* += 1;
        };
        for (counts.values) |c| try testing.expect(c > n * n / 10);
    }
}

test "borders are few and clean: most cells match all their neighbours, hardly any stands alone" {
    const b: Biomes = .{};
    const n = 200;
    // With a rim, so every cell counted has its neighbours.
    var map: [n + 2][n + 2]Biome = undefined;
    for (&map, 0..) |*row, q| for (row, 0..) |*m, r| {
        m.* = b.at(.{ .q = @as(i32, @intCast(q)) - n / 2, .r = @as(i32, @intCast(r)) - n / 2 });
    };
    var inside: usize = 0;
    var alone: usize = 0;
    for (1..n + 1) |i| for (1..n + 1) |j| {
        const cell: Hex = .{ .q = @intCast(i), .r = @intCast(j) };
        var same: usize = 0;
        for (cell.neighbors()) |c| same += @intFromBool(map[@intCast(c.q)][@intCast(c.r)] == map[i][j]);
        inside += @intFromBool(same == 6);
        alone += @intFromBool(same == 0);
    };
    try testing.expect(inside > n * n * 8 / 10 and inside < n * n);
    try testing.expect(alone < n * n / 1000);
}

test "a tri's cell doesn't depend on its corners' order, and a quad's halves share it" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var checked: usize = 0;
    var it = chunk.ringIterator();
    while (it.next()) |item| for (item.tris, 0..) |t, i| {
        const cell = cellOf(&.{ t.a, t.b, t.c });
        for ([_][3]Vec3{ .{ t.a, t.c, t.b }, .{ t.b, t.a, t.c }, .{ t.b, t.c, t.a }, .{ t.c, t.a, t.b }, .{ t.c, t.b, t.a } }) |v| {
            try testing.expectEqual(cell, cellOf(&v));
        }
        if (i < item.cell.n_quad_tris and i % 2 == 1) {
            const first = item.tris[i - 1];
            try testing.expectEqual(cellOf(&.{ first.a, first.b, first.c }), cell);
        }
        checked += 1;
    };
    try testing.expectEqual(chunk.seam_tris.len, checked);
}

test "ofPart agrees with cellOf on every part" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    for (chunk.cells, 0..) |c, i| for (0..Part.per_cell) |k| {
        const part: Part = .of(chunk.cellTris(i), @intCast(k));
        try testing.expectEqual(cellOf(part.slice()), cellOfPart(c.hex(), @intCast(k)));
    };
}
