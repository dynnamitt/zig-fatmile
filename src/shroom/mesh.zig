//! A shroom's triangles, as its three.js preview drew them. Every ring is a
//! hexagon: the stem's jittered outline or the cap's regular one, scaled
//! (`Species.Rings`), round the upright axis.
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
const std = @import("std");
const geom = @import("geom");
const Form = @import("Form.zig");
const Species = @import("Species.zig");
const Lod = geom.Lod;
const Vec3 = geom.Vec3;
const color = geom.color;

/// Tris per shroom at level `lod`.
pub fn tris(lod: Lod) usize {
    const cap: usize = switch (lod) {
        .near => 6 + 12 + 2 * 12 + 6,
        .far => 6 + 12 + 6,
    };
    return stemTris(lod) + cap;
}

/// How many of them are its stem's; they come first, and the cap's follow.
pub fn stemTris(lod: Lod) usize {
    return switch (lod) {
        .near => 4 * 12,
        .far => 2 * 12,
    };
}

/// How far the base ring sinks below the ground beyond its `sink`, as a
/// fraction of the stem's reach, so no sliver of a gap shows.
const bury = 0.03;

/// The height of the bottom of the base ring of `f`, standing at height `y`
/// and sunk by `sink`.
pub fn baseY(f: Form, y: f32, sink: f32) f32 {
    return y - sink - bury * f.stem_reach;
}

/// Writes the `tris(lod)` tris of `f`, every one wound counter-clockwise seen
/// from outside it, the stem's first.
/// @param w {anytype} takes them, each corner a point in the world:
///   `fn band(lo: [6]Vec3, hi: [6]Vec3, color: u32) void`, the 12 between two rings;
///   `fn gradient(lo: [6]Vec3, hi: [6]Vec3, lo_color: u32, hi_color: u32) void`, likewise;
///   `fn fan(apex: Vec3, ring: [6]Vec3, color: u32, down: bool) void`, the 6 from a ring to its middle.
/// @param center {Vec3} where its base stands.
/// @param sink {f32} how far the base sinks below that, on a slope.
/// @param ground {u32} the ground's colour there.
pub fn write(w: anytype, f: Form, center: Vec3, sink: f32, ground: u32, lod: Lod) void {
    const sp = Species.of(f.species);
    const look = sp.look(f.age);
    const g = look.rings;
    const c = look.colors;
    const cap_color = color.scale(c.cap, f.tone);
    const margin = color.scale(c.margin, f.tone);
    const cap = f.capCorners();
    const ch = f.top - f.underside;
    const at: Axis = .{ .center = center };

    const base_y = baseY(f, center.y, sink) - center.y;
    const base = at.ring(f.stem, g.base, base_y);
    const neck = at.ring(f.stem, g.neck, f.underside + g.neck_at * ch);
    // The foot lies on the line from the base to the bulge at both levels,
    // so it looks the same at either.
    const bulge_y = g.bulge_at * f.underside;
    const foot_y = sp.foot_at * f.underside;
    const foot = at.ring(f.stem, std.math.lerp(g.base, 1, (foot_y - base_y) / (bulge_y - base_y)), foot_y);
    w.gradient(base, foot, color.scale(ground, sp.foot_light), sp.stem);
    const lip = at.ring(cap, 1, f.underside + g.lip_at * ch);
    const crown = at.ring(cap, g.crown, f.underside + g.crown_at * ch);
    const pore_mid = at.above(f.underside + g.pore_mid * ch);
    switch (lod) {
        .near => {
            const bulge = at.ring(f.stem, 1, bulge_y);
            const net = at.ring(f.stem, g.net, g.net_at * f.underside);
            w.band(foot, bulge, sp.stem);
            w.band(bulge, net, sp.stem);
            w.band(net, neck, sp.net);
            const pore = at.ring(cap, g.pore, f.underside);
            w.fan(pore_mid, pore, c.pores, true);
            w.band(pore, lip, color.lerp(c.pores, margin, 0.35));
            const shoulder = at.ring(cap, g.shoulder, f.underside + g.shoulder_at * ch);
            w.band(lip, shoulder, margin);
            w.band(shoulder, crown, cap_color);
        },
        .far => {
            w.band(foot, neck, sp.stem);
            w.fan(pore_mid, lip, c.pores, true);
            w.band(lip, crown, cap_color);
        },
    }
    w.fan(at.above(f.top), crown, cap_color, false);
}

/// World points round a shroom's axis.
const Axis = struct {
    center: Vec3,

    /// The point on the axis `y` above the base's centre.
    fn above(a: Axis, y: f32) Vec3 {
        return a.center.add(Vec3.up.scale(y));
    }

    /// `corners` (offsets from the axis) scaled by `k`, `y` above the base's centre.
    fn ring(a: Axis, corners: [6]Vec3, k: f32, y: f32) [6]Vec3 {
        var out: [6]Vec3 = undefined;
        for (&out, corners) |*o, p| o.* = a.center.add(p.scale(k)).add(Vec3.up.scale(y));
        return out;
    }
};

const testing = std.testing;

/// Counts the tris it is handed, and keeps how low and high they reach.
const Probe = struct {
    n: usize = 0,
    lo: f32 = std.math.inf(f32),
    hi: f32 = -std.math.inf(f32),

    fn see(p: *Probe, points: []const Vec3) void {
        for (points) |v| {
            p.lo = @min(p.lo, v.y);
            p.hi = @max(p.hi, v.y);
        }
    }
    pub fn band(p: *Probe, lo: [6]Vec3, hi: [6]Vec3, _: u32) void {
        p.see(&lo);
        p.see(&hi);
        p.n += 12;
    }
    pub fn gradient(p: *Probe, lo: [6]Vec3, hi: [6]Vec3, _: u32, _: u32) void {
        p.band(lo, hi, 0);
    }
    pub fn fan(p: *Probe, apex: Vec3, ring: [6]Vec3, _: u32, _: bool) void {
        p.see(&.{apex});
        p.see(&ring);
        p.n += 6;
    }
};

test "any writer gets `tris` tris, from the sunk base to the cap's top" {
    for (std.enums.values(Species.Age)) |age| for (std.enums.values(Lod)) |lod| {
        const f: Form = .forTest(age, 0.4, 1.2, 1.2, 1.6);
        var p: Probe = .{};
        write(&p, f, .{ .x = 3, .y = 2, .z = -1 }, 0.1, 0xFFFFFFFF, lod);
        try testing.expectEqual(tris(lod), p.n);
        try testing.expectApproxEqAbs(baseY(f, 2, 0.1), p.lo, 1e-5);
        try testing.expectApproxEqAbs(3.6, p.hi, 1e-5);
    };
}
