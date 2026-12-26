//! A rock's triangles.
//!
//! - `near`: base → wall → top: the near-vertical wall, the inset bevel ring
//!   and the flat top. 28 tris.
//! - `far`: base straight to the top. 16 tris.
//!
//! The base rests on the ground, so it has no underside.
const std = @import("std");
const geom = @import("geom");
const Form = @import("Form.zig");
const Material = @import("Material.zig");
const Lod = geom.Lod;
const Vec3 = geom.Vec3;

/// A hexagonal top as a fan from its first corner.
const top_tris = 4;

/// Tris per rock at level `lod`.
pub fn tris(lod: Lod) usize {
    return switch (lod) {
        .near => 2 * 6 * 2 + top_tris,
        .far => 6 * 2 + top_tris,
    };
}

/// Writes the `tris(lod)` tris of `f` at `center`, every one wound
/// counter-clockwise seen from outside it.
/// @param w {anytype} takes them, each corner a point in the world:
///   `fn band(lo: [6]Vec3, hi: [6]Vec3, color: u32) void`, the 12 between two rings;
///   `fn tri(corners: [3]Vec3, color: u32) void`.
/// @param material {Material} its mineral's.
/// @param ground {u32} the ground's colour under it.
pub fn write(w: anytype, f: Form, center: Vec3, material: Material, ground: u32, lod: Lod) void {
    const m = material.on(ground);
    const base = f.ring(center, .base);
    const top = f.ring(center, .top);
    switch (lod) {
        .near => {
            const wall = f.ring(center, .wall);
            w.band(base, wall, m.side);
            w.band(wall, top, m.bevel);
        },
        .far => w.band(base, top, m.side),
    }
    for (1..1 + top_tris) |k| w.tri(.{ top[0], top[k], top[k + 1] }, m.top);
}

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
    pub fn tri(p: *Probe, corners: [3]Vec3, _: u32) void {
        p.see(&corners);
        p.n += 1;
    }
};

test "any writer gets `tris` tris, from the base to the top" {
    const material: Material = .{ .side = 0x000000FF, .bevel = 0x000000FF, .top = 0x000000FF, .ground_blend = 0 };
    for (std.enums.values(Lod)) |lod| {
        var p: Probe = .{};
        write(&p, .forTest(0.5, 0.3), .{ .x = 3, .y = 2, .z = -1 }, material, 0xFFFFFFFF, lod);
        try testing.expectEqual(tris(lod), p.n);
        try testing.expectApproxEqAbs(2, p.lo, 1e-6);
        try testing.expectApproxEqAbs(2.3, p.hi, 1e-6);
    }
}
