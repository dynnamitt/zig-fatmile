//! Shrooms' meshes (`PropMesh`), as their three.js preview drew them. Every
//! ring is a hexagon: the stem's jittered outline or the cap's regular one,
//! scaled (`Species.Rings`), round the upright axis.
//!
//! - `near`: stem in 4 bands (base → foot → bulge → net band → neck), the
//!   pore disc (a concave fan) and the rim inside the lip, the bun in 2
//!   bands (lip → shoulder → crown) and a top fan. 96 tris.
//! - `far`: stem in 2 bands (base → foot → neck), the pore disc straight to
//!   the lip, 1 bun band and the top fan. 48 tris.
//!
//! The stem's foot fades up from the ground's colour, lightened
//! (`Species.foot_light`), to the stem's at `Species.foot_at`. The cap and
//! its margin are scaled by the shroom's `tone`.
//! - `infants`: the infants alone, at the far level (their only one), shown
//!   only within `infant_distance`: past that they're tiny, and there are many.
//!
//! `near` and `far` hold every shroom but the infants.
const std = @import("std");
const Shroom = @import("Shroom.zig");
const Species = @import("Species.zig");
const ChunkMesh = @import("ChunkMesh.zig");
const PropMesh = @import("PropMesh.zig");
const Aabb = @import("Aabb.zig");
const Vec3 = @import("vec.zig").Vec3;
const palette = @import("palette.zig");

pub const Which = enum {
    near,
    far,
    infants,

    /// Whether `s` belongs in this mesh.
    pub fn holds(w: Which, s: Shroom) bool {
        return (s.age == .infant) == (w == .infants);
    }

    /// The mesh that draws `s` up close.
    pub fn closeUp(s: Shroom) Which {
        return if (s.age == .infant) .infants else .near;
    }

    /// The level its shrooms are drawn at.
    pub fn lod(w: Which) PropMesh.Lod {
        return if (w == .near) .near else .far;
    }
};

/// Infants farther from the eye than this (horizontally, in metres) aren't
/// drawn: where the size cull (`PropMesh.cull_per_metre`) ends the biggest.
pub const infant_distance: f32 = PropMesh.cull_per_metre * Species.of(.steinsopp).shape(.infant).cap_reach[1];

/// Tris per shroom at level `lod`.
pub fn tris(lod: PropMesh.Lod) usize {
    const cap: usize = switch (lod) {
        .near => 6 + 12 + 2 * 12 + 6,
        .far => 6 + 12 + 6,
    };
    return stemTris(lod) + cap;
}

/// How many of them are its stem's; they come first, and the cap's follow.
pub fn stemTris(lod: PropMesh.Lod) usize {
    return switch (lod) {
        .near => 4 * 12,
        .far => 2 * 12,
    };
}

/// How far the base ring sinks below the ground beyond `Shroom.sink`, as a
/// fraction of the stem's reach, so no sliver of a gap shows.
const bury = 0.03;

/// The box round every vertex of the shrooms in `shrooms` that `which`
/// holds, at either level, for culling: built before a mesh is, so a chunk
/// knows whether it wants one. Empty if it holds none.
pub fn bounds(shrooms: []const Shroom, which: Which) Aabb {
    var b: Aabb = .empty;
    for (shrooms) |s| {
        if (!which.holds(s)) continue;
        const r = s.reach();
        b = b.include(.{ .x = s.center.x - r, .y = baseY(s), .z = s.center.z - r });
        b = b.include(.{ .x = s.center.x + r, .y = s.topY(), .z = s.center.z + r });
    }
    return b;
}

/// The height of the bottom of `s`'s base ring.
fn baseY(s: Shroom) f32 {
    return s.center.y - s.sink - bury * s.stem_reach;
}

/// The mesh of the shrooms in `shrooms` that `which` holds, every tri wound
/// counter-clockwise seen from outside the shroom.
/// @param style {ChunkMesh.Style} the sun and ambient light.
/// @returns {PropMesh} free with `deinit`.
pub fn build(gpa: std.mem.Allocator, shrooms: []const Shroom, which: Which, style: ChunkMesh.Style) error{OutOfMemory}!PropMesh {
    var n: usize = 0;
    for (shrooms) |s| n += @intFromBool(which.holds(s));
    var w: PropMesh.Writer = try .init(gpa, n * tris(which.lod()), style);
    for (shrooms) |s| if (which.holds(s)) write(&w, s, which.lod());
    return w.finish();
}

fn write(w: *PropMesh.Writer, s: Shroom, lod: PropMesh.Lod) void {
    // Infants are culled by size, like stones; big ones show to the fog.
    w.prop(s.center, s.shade, if (s.age == .infant) s.cap_reach else null);
    const sp = Species.of(s.species);
    const sh = sp.shape(s.age);
    const g = sh.rings;
    const c = sh.colors;
    const cap_color = palette.scale(c.cap, s.tone);
    const margin = palette.scale(c.margin, s.tone);
    const cap = s.capCorners();
    const ch = s.top - s.underside;
    const at: Axis = .{ .s = s };

    const base_y = baseY(s) - s.center.y;
    const base = at.stem(g.base, base_y);
    const neck = at.stem(g.neck, s.underside + g.neck_at * ch);
    // The foot lies on the line from the base to the bulge at both levels,
    // so it looks the same at either.
    const bulge_y = g.bulge_at * s.underside;
    const foot_y = sp.foot_at * s.underside;
    const foot = at.stem(std.math.lerp(g.base, 1, (foot_y - base_y) / (bulge_y - base_y)), foot_y);
    const ground = palette.scale(w.style.groundColor(s.center.y), sp.foot_light);
    w.gradient(base, foot, ground, sp.stem);
    const lip = at.ring(cap, 1, s.underside + g.lip_at * ch);
    const crown = at.ring(cap, g.crown, s.underside + g.crown_at * ch);
    const pore_mid = s.center.add(Vec3.up.scale(s.underside + g.pore_mid * ch));
    const top = s.center.add(Vec3.up.scale(s.top));
    switch (lod) {
        .near => {
            const bulge = at.stem(1, bulge_y);
            const net = at.stem(g.net, g.net_at * s.underside);
            w.band(foot, bulge, sp.stem);
            w.band(bulge, net, sp.stem);
            w.band(net, neck, sp.net);
            const pore = at.ring(cap, g.pore, s.underside);
            w.fan(pore_mid, pore, c.pores, true);
            w.band(pore, lip, palette.lerp(c.pores, margin, 0.35));
            const shoulder = at.ring(cap, g.shoulder, s.underside + g.shoulder_at * ch);
            w.band(lip, shoulder, margin);
            w.band(shoulder, crown, cap_color);
        },
        .far => {
            w.band(foot, neck, sp.stem);
            w.fan(pore_mid, lip, c.pores, true);
            w.band(lip, crown, cap_color);
        },
    }
    w.fan(top, crown, cap_color, false);
}

/// World rings round a shroom's axis.
const Axis = struct {
    s: Shroom,

    /// The stem's outline scaled by `k`, `y` above the base's centre.
    fn stem(r: Axis, k: f32, y: f32) [6]Vec3 {
        return r.ring(r.s.stem, k, y);
    }

    /// `corners` (offsets from the axis) scaled by `k`, `y` above the base's centre.
    fn ring(r: Axis, corners: [6]Vec3, k: f32, y: f32) [6]Vec3 {
        var out: [6]Vec3 = undefined;
        for (&out, corners) |*o, p| o.* = r.s.center.add(p.scale(k)).add(Vec3.up.scale(y));
        return out;
    }
};

const testing = std.testing;

fn testShroom(age: Species.Age, center: Vec3, sink: f32) Shroom {
    // A slightly irregular stem, counter-clockwise seen from above.
    const r = [6]f32{ 1, 0.93, 0.97, 1, 0.9, 0.95 };
    var stem: [6]Vec3 = undefined;
    for (&stem, r, 0..) |*o, k, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i)) + 0.05 * k;
        o.* = .{ .x = @cos(a) * k * 0.4, .y = 0, .z = -@sin(a) * k * 0.4 };
    }
    return .{ .species = .steinsopp, .age = age, .cell = .zero, .part = 0, .center = center, .stem = stem, .stem_reach = 0.4, .cap_reach = 1.2, .cap_turn = 0.3, .underside = 1.2, .top = 1.6, .sink = sink, .shade = 0.95, .tone = 1 };
}

test "each mesh's tri count; every tri faces out of the shroom; the box holds them all" {
    const shrooms = [_]Shroom{
        testShroom(.adult, .{ .x = 2, .y = 1, .z = -3 }, 0),
        testShroom(.infant, .zero, 0),
        testShroom(.ancient, .{ .x = -5, .y = 2, .z = 1 }, 0.2),
        testShroom(.youth, .{ .x = 9, .y = 0, .z = 0 }, 0.05),
    };
    for ([_]Which{ .near, .far, .infants }) |which| {
        const box = bounds(&shrooms, which);
        const m = try build(testing.allocator, &shrooms, which, .{});
        defer m.deinit(testing.allocator);
        const per = tris(which.lod());
        const held: usize = if (which == .infants) 1 else 3;
        try testing.expectEqual(held * per * 3, m.vertexCount());
        for (0..m.vertexCount() / 3) |t| {
            const v = m.triangle(t);
            for (v) |q| {
                try testing.expect(q.x >= box.min.x and q.x <= box.max.x and q.y >= box.min.y and q.y <= box.max.y and q.z >= box.min.z and q.z <= box.max.z);
            }
            const center: Vec3 = .{ .x = m.centers[t * 6], .y = 0, .z = m.centers[t * 6 + 1] };
            var s: ?Shroom = null;
            for (shrooms) |x| if (x.center.x == center.x and x.center.z == center.z) {
                s = x;
            };
            try testing.expect(which.holds(s.?));
            const n = v[1].sub(v[0]).cross(v[2].sub(v[0]));
            const apex = for (v) |q| {
                if (@abs(q.x - center.x) < 1e-5 and @abs(q.z - center.z) < 1e-5) break q;
            } else null;
            if (apex) |a| {
                // A fan: the top faces up, the pore disc down.
                try testing.expect(if (a.y == s.?.topY()) n.y > 0 else n.y < 0);
            } else {
                // A band faces away from the axis.
                const mid = v[0].add(v[1]).add(v[2]).scale(1.0 / 3.0).sub(s.?.center);
                try testing.expect(n.x * mid.x + n.z * mid.z > 0);
            }
        }
    }
}

test "the base sinks with the slope; the box reaches the cap's corners and top" {
    const s = testShroom(.ancient, .{ .x = 1, .y = 2, .z = 3 }, 0.3);
    const b = bounds(&.{s}, .far);
    try testing.expect(bounds(&.{s}, .infants).isEmpty());
    try testing.expectApproxEqAbs(2 - 0.3 - bury * 0.4, b.min.y, 1e-6);
    try testing.expectEqual(s.topY(), b.max.y);
    try testing.expectApproxEqAbs(1 - 1.2, b.min.x, 1e-6);
    try testing.expectApproxEqAbs(3 + 1.2, b.max.z, 1e-6);
}

test "the stem's foot fades from the ground's colour, lightened, to the stem's; the cap takes the tone" {
    const style: ChunkMesh.Style = .{};
    const sp = Species.of(.steinsopp);
    var s = testShroom(.adult, .{ .x = 0, .y = 8, .z = 0 }, 0);
    s.tone = 0.8;
    for ([_]PropMesh.Lod{ .near, .far }) |lod| {
        const m = try build(testing.allocator, &.{s}, if (lod == .near) .near else .far, style);
        defer m.deinit(testing.allocator);
        // The first tri: base, base, foot; its normal lights all three alike.
        const v = m.triangle(0);
        const light = lightOf(style, v) * s.shade;
        const ground = palette.scale(style.groundColor(8), sp.foot_light);
        try testing.expectEqual(palette.shade(ground, light), std.mem.readInt(u32, m.colors[0..4], .big));
        try testing.expectEqual(palette.shade(sp.stem, light), std.mem.readInt(u32, m.colors[8..12], .big));
        try testing.expectApproxEqAbs(s.center.y + sp.foot_at * s.underside, v[2].y, 1e-5);
        try testing.expect(palette.luma(ground) > palette.luma(style.groundColor(8)));
        // The last tri is the top fan's: the toned cap colour.
        const last = m.vertexCount() - 1;
        const cap = palette.scale(sp.shape(.adult).colors.cap, 0.8);
        const top_light = lightOf(style, m.triangle(last / 3)) * s.shade;
        try testing.expectEqual(palette.shade(cap, top_light), std.mem.readInt(u32, m.colors[last * 4 ..][0..4], .big));
    }
}

fn lightOf(style: ChunkMesh.Style, v: [3]Vec3) f32 {
    return style.light(v[1].sub(v[0]).cross(v[2].sub(v[0])).normalize());
}

test "shroom colours: caps darken with age, pores turn from cream to olive, stems stay pale" {
    const sp = Species.of(.steinsopp);
    var last_cap: f32 = std.math.inf(f32);
    var last_pores: f32 = std.math.inf(f32);
    for (std.enums.values(Species.Age)) |age| {
        const c = sp.shape(age).colors;
        try testing.expect(palette.luma(c.cap) < last_cap);
        try testing.expect(palette.luma(c.pores) < last_pores);
        try testing.expect(palette.luma(c.margin) > palette.luma(c.cap));
        last_cap = palette.luma(c.cap);
        last_pores = palette.luma(c.pores);
    }
    try testing.expect(palette.luma(sp.stem) > palette.luma(palette.sand));
}
