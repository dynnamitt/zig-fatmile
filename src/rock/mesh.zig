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
const minerals = @import("minerals.zig");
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
/// @param ground {u32} the ground's colour under it.
pub fn write(w: anytype, f: Form, center: Vec3, ground: u32, lod: Lod) void {
    const c = minerals.of(f.mineral).material.on(ground);
    const base = f.ring(center, .base);
    const top = f.ring(center, .top);
    switch (lod) {
        .near => {
            const wall = f.ring(center, .wall);
            w.band(base, wall, c.side);
            w.band(wall, top, c.bevel);
        },
        .far => w.band(base, top, c.side),
    }
    for (1..1 + top_tris) |k| w.tri(.{ top[0], top[k], top[k + 1] }, c.top);
}

const testing = std.testing;

test "any writer gets `tris` tris, from the base to the top" {
    for (std.enums.values(Lod)) |lod| {
        var p: geom.Probe = .{};
        write(&p, .forTest(0.5, 0.3), .{ .x = 3, .y = 2, .z = -1 }, 0xFFFFFFFF, lod);
        try testing.expectEqual(tris(lod), p.tris);
        try testing.expectApproxEqAbs(2, p.lo, 1e-6);
        try testing.expectApproxEqAbs(2.3, p.hi, 1e-6);
    }
}
