//! Stones' meshes (`PropMesh`) at one level of detail.
//!
//! - `near`: base → wall → top: the near-vertical wall, the inset bevel ring
//!   and the flat top. 28 tris a stone.
//! - `far`: base straight to the top. 16 tris a stone.
//!
//! The base rests on the terrain, so it has no underside. A stone hanging
//! over its part (`stones.hangsOver`) onto lower ground shows a gap there.
const std = @import("std");
const Stone = @import("Stone.zig");
const ChunkMesh = @import("ChunkMesh.zig");
const PropMesh = @import("PropMesh.zig");
const geom = @import("geom");
const Vec3 = geom.Vec3;
const palette = @import("palette.zig");
const Lod = PropMesh.Lod;

/// A hexagonal top as a fan from its first corner.
const top_tris = 4;
/// How far a stone's colours lean to the ground's at its centre
/// (`ChunkMesh.Style.groundUnder`), so it sits in the terrain under it.
pub const ground_blend: f32 = 0.55;

/// Tris per stone at level `lod`.
pub fn tris(lod: Lod) usize {
    return switch (lod) {
        .near => 2 * 6 * 2 + top_tris,
        .far => 6 * 2 + top_tris,
    };
}

/// The mesh of `stones` at level `lod`, every tri wound counter-clockwise
/// seen from outside the stone.
/// @param style {ChunkMesh.Style} the sun and ambient light.
/// @returns {PropMesh} free with `deinit`.
pub fn build(gpa: std.mem.Allocator, stones: []const Stone, lod: Lod, style: ChunkMesh.Style) error{OutOfMemory}!PropMesh {
    var w: PropMesh.Writer = try .init(gpa, stones.len * tris(lod), style);
    for (stones) |s| {
        w.prop(s.center, s.shade, s.reach);
        const ground = style.groundUnder(s);
        const side = geom.color.lerp(palette.stone_side, ground, ground_blend);
        const base = s.ring(.base);
        const top = s.ring(.top);
        switch (lod) {
            .near => {
                const wall = s.ring(.wall);
                w.band(base, wall, side);
                w.band(wall, top, geom.color.lerp(palette.stone_bevel, ground, ground_blend));
            },
            .far => w.band(base, top, side),
        }
        const top_color = geom.color.lerp(palette.stone_top, ground, ground_blend);
        for (1..1 + top_tris) |k| w.tri(.{ top[0], top[k], top[k + 1] }, top_color);
    }
    return w.finish();
}

const testing = std.testing;

fn testStone(center: Vec3, up: Vec3) Stone {
    // An irregular hexagon, counter-clockwise round `up` (here, +y).
    const r = [6]f32{ 1, 0.8, 0.9, 1, 0.7, 0.85 };
    var outline: [6]Vec3 = undefined;
    for (&outline, r, 0..) |*o, k, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i)) + 0.1 * k;
        o.* = .{ .x = @cos(a) * k * 0.4, .y = 0, .z = -@sin(a) * k * 0.4 };
    }
    return .{ .cell = .zero, .part = 0, .center = center, .up = up, .outline = outline, .reach = 0.4, .margin = 0, .height = 0.25, .inset = 0.6, .shade = 0.9 };
}

test "each level's tri count, and every tri faces out of the stone" {
    const stones = [_]Stone{ testStone(.{ .x = 2, .y = 1, .z = -3 }, Vec3.up), testStone(.zero, Vec3.up) };
    inline for (.{ Lod.near, Lod.far }) |lod| {
        const m = try build(testing.allocator, &stones, lod, .{});
        defer m.deinit(testing.allocator);
        try testing.expectEqual(stones.len * tris(lod) * 3, m.vertexCount());
        for (0..m.vertexCount() / 3) |t| {
            const a, const b, const c = m.triangle(t);
            const s = stones[t / tris(lod)];
            // The stone's middle, halfway up: every face looks away from it.
            const inside = s.center.add(s.up.scale(s.height / 2));
            const mid = a.add(b).add(c).scale(1.0 / 3.0);
            try testing.expect(b.sub(a).cross(c.sub(a)).dot(mid.sub(inside)) > 0);
            // Each vertex carries its stone's centre.
            try testing.expectEqual(s.center.x, m.centers[t * 6]);
            try testing.expectEqual(s.center.z, m.centers[t * 6 + 5]);
        }
        // Alpha: the stone's size.
        try testing.expectEqual(@as(u8, @intFromFloat(@round(0.4 / PropMesh.max_size * 0xFE))), m.colors[3]);
    }
}

test "the top is lit as a level face of stone colour, leaning to the ground's" {
    const stones = [_]Stone{testStone(.zero, Vec3.up)};
    const style: ChunkMesh.Style = .{};
    const m = try build(testing.allocator, &stones, .far, style);
    defer m.deinit(testing.allocator);
    const last = m.vertexCount() - 1;
    const top = geom.color.lerp(palette.stone_top, style.groundUnder(stones[0]), ground_blend);
    const want = geom.color.shade(top, style.light(Vec3.up) * stones[0].shade);
    // RGB only: alpha holds the size.
    try testing.expectEqual(want >> 8, std.mem.readInt(u32, m.colors[last * 4 ..][0..4], .big) >> 8);
}

test "stones read darker than any biome's middle ground, tops lighter than sides" {
    for (palette.ground_ramps.values) |stops| try testing.expect(geom.color.luma(palette.stone_top) < geom.color.luma(stops[1]));
    try testing.expect(geom.color.luma(palette.stone_side) < geom.color.luma(palette.stone_top));
}
