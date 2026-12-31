//! Stones' meshes (`PropMesh`) at one level of detail: the library's tris
//! (`rock.mesh`). A stone hanging over its part (`stones.hangsOver`) onto lower
//! ground shows a gap there, as it has no underside. A pebble (decor) is all
//! the ground's colour, so only its light sets it apart.
const std = @import("std");
const rock = @import("rock");
const Stone = @import("Stone.zig");
const ChunkMesh = @import("ChunkMesh.zig");
const PropMesh = @import("PropMesh.zig");
const geom = @import("geom");
const Vec3 = geom.Vec3;
const Lod = PropMesh.Lod;

/// Tris per stone at a level.
pub const tris = rock.mesh.tris;

/// The mesh of `stones` at level `lod`, every tri wound counter-clockwise
/// seen from outside the stone.
/// @param style {ChunkMesh.Style} the sun and ambient light.
/// @param decor_reach {f32} a stone of less reach is a pebble (`stones.Pool.decor_reach`).
/// @returns {PropMesh} free with `deinit`.
pub fn build(gpa: std.mem.Allocator, stones: []const Stone, lod: Lod, style: ChunkMesh.Style, decor_reach: f32) error{OutOfMemory}!PropMesh {
    var w: PropMesh.Writer = try .init(gpa, stones.len * tris(lod), style);
    for (stones) |s| {
        w.prop(s.center, s.form.shade, s.form.reach);
        const ground = style.groundUnder(s);
        const colors: rock.Material.Colors = if (s.form.reach < decor_reach)
            .{ .side = ground, .bevel = ground, .top = ground }
        else
            rock.minerals.of(s.form.mineral).material.on(ground);
        rock.mesh.write(&w, s.form, s.center, colors, lod);
    }
    return w.finish();
}

const testing = std.testing;
const Biomes = @import("Biomes.zig");
const palette = @import("palette.zig");

fn testStone(center: Vec3) Stone {
    // An irregular hexagon, counter-clockwise from above.
    const r = [6]f32{ 1, 0.8, 0.9, 1, 0.7, 0.85 };
    var outline: [6]Vec3 = undefined;
    for (&outline, r, 0..) |*o, k, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i)) + 0.1 * k;
        o.* = .{ .x = @cos(a) * k * 0.4, .y = 0, .z = -@sin(a) * k * 0.4 };
    }
    var s: Stone = .forTest(center, 0.4, 0.25);
    s.form.outline = outline;
    s.form.shade = 0.9;
    return s;
}

test "each level's tri count, and every tri faces out of the stone" {
    const stones = [_]Stone{ testStone(.{ .x = 2, .y = 1, .z = -3 }), testStone(.zero) };
    inline for (.{ Lod.near, Lod.far }) |lod| {
        const m = try build(testing.allocator, &stones, lod, .{}, 0);
        defer m.deinit(testing.allocator);
        try testing.expectEqual(stones.len * tris(lod) * 3, m.vertexCount());
        for (0..m.vertexCount() / 3) |t| {
            const a, const b, const c = m.triangle(t);
            const s = stones[t / tris(lod)];
            // The stone's middle, halfway up: every face looks away from it.
            const inside = s.center.add(s.form.up.scale(s.form.height / 2));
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
    const stones = [_]Stone{testStone(.zero)};
    const style: ChunkMesh.Style = .{};
    const m = try build(testing.allocator, &stones, .far, style, 0);
    defer m.deinit(testing.allocator);
    const last = m.vertexCount() - 1;
    const top = rock.minerals.of(.basalt).material.on(style.groundUnder(stones[0])).top;
    const want = geom.color.shade(top, style.light(Vec3.up) * stones[0].form.shade);
    // RGB only: alpha holds the size.
    try testing.expectEqual(want >> 8, std.mem.readInt(u32, m.colors[last * 4 ..][0..4], .big) >> 8);
}

test "a pebble is the ground's colour all over, a stone its mineral's" {
    const stones = [_]Stone{testStone(.zero)};
    const style: ChunkMesh.Style = .{};
    const ground = style.groundUnder(stones[0]);
    const pebble = try build(testing.allocator, &stones, .near, style, stones[0].form.reach + 0.01);
    defer pebble.deinit(testing.allocator);
    for (0..pebble.vertexCount() / 3) |t| {
        const a, const b, const c = pebble.triangle(t);
        const want = geom.color.shade(ground, style.light(b.sub(a).cross(c.sub(a)).normalize()) * stones[0].form.shade);
        try testing.expectEqual(want >> 8, std.mem.readInt(u32, pebble.colors[t * 12 ..][0..4], .big) >> 8);
    }
    const stone = try build(testing.allocator, &stones, .near, style, stones[0].form.reach);
    defer stone.deinit(testing.allocator);
    try testing.expect(!std.mem.eql(u8, pebble.colors, stone.colors));
}

test "every mineral can be told from the ground and from the others, in every biome at any height" {
    const kinds = std.enums.values(rock.minerals.Kind);
    for (std.enums.values(Biomes.Biome)) |biome| for (0..51) |i| {
        const ground = palette.ground(biome, @as(f32, @floatFromInt(i)) / 50);
        for (kinds, 0..) |kind, k| {
            const top = rock.minerals.of(kind).material.on(ground).top;
            try testing.expect(geom.color.difference(top, ground) > 8);
            for (kinds[k + 1 ..]) |other| try testing.expect(geom.color.difference(top, rock.minerals.of(other).material.on(ground).top) > 20);
        }
    };
}
