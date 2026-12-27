//! Stones' meshes (`PropMesh`) at one level of detail: the library's tris
//! (`rock.mesh`). A stone hanging over its part (`stones.hangsOver`) onto lower
//! ground shows a gap there, as it has no underside.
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
/// @returns {PropMesh} free with `deinit`.
pub fn build(gpa: std.mem.Allocator, stones: []const Stone, lod: Lod, style: ChunkMesh.Style) error{OutOfMemory}!PropMesh {
    var w: PropMesh.Writer = try .init(gpa, stones.len * tris(lod), style);
    for (stones) |s| {
        w.prop(s.center, s.form.shade, s.form.reach);
        rock.mesh.write(&w, s.form, s.center, style.groundUnder(s), lod);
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
        const m = try build(testing.allocator, &stones, lod, .{});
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
    const m = try build(testing.allocator, &stones, .far, style);
    defer m.deinit(testing.allocator);
    const last = m.vertexCount() - 1;
    const top = rock.minerals.of(.basalt).material.on(style.groundUnder(stones[0])).top;
    const want = geom.color.shade(top, style.light(Vec3.up) * stones[0].form.shade);
    // RGB only: alpha holds the size.
    try testing.expectEqual(want >> 8, std.mem.readInt(u32, m.colors[last * 4 ..][0..4], .big) >> 8);
}

/// How different two colours look: their distance in CIELAB, where about 2 is
/// the least one sees side by side.
fn difference(a: u32, b: u32) f32 {
    const p = lab(a);
    const q = lab(b);
    return @sqrt((p[0] - q[0]) * (p[0] - q[0]) + (p[1] - q[1]) * (p[1] - q[1]) + (p[2] - q[2]) * (p[2] - q[2]));
}

fn lab(c: u32) [3]f32 {
    var l: [3]f32 = undefined;
    for (geom.color.rgb(c), &l) |v, *o| o.* = if (v <= 10) v / 255 / 12.92 else std.math.pow(f32, (v / 255 + 0.055) / 1.055, 2.4);
    const x = root((0.4124 * l[0] + 0.3576 * l[1] + 0.1805 * l[2]) / 0.95047);
    const y = root(0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]);
    const z = root((0.0193 * l[0] + 0.1192 * l[1] + 0.9505 * l[2]) / 1.08883);
    return .{ 116 * y - 16, 500 * (x - y), 200 * (y - z) };
}

fn root(t: f32) f32 {
    return if (t > 0.008856) std.math.cbrt(t) else 7.787 * t + 16.0 / 116.0;
}

test "every mineral can be told from the ground and from the others, in every biome at any height" {
    const kinds = std.enums.values(rock.minerals.Kind);
    for (std.enums.values(Biomes.Biome)) |biome| for (0..51) |i| {
        const ground = palette.ground(biome, @as(f32, @floatFromInt(i)) / 50);
        for (kinds, 0..) |kind, k| {
            const top = rock.minerals.of(kind).material.on(ground).top;
            try testing.expect(difference(top, ground) > 8);
            for (kinds[k + 1 ..]) |other| try testing.expect(difference(top, rock.minerals.of(other).material.on(ground).top) > 20);
        }
    };
}
