//! A mesh writer that only looks, for the shape libraries' tests: it counts
//! the tris it is handed, and keeps how low and high they reach.
const std = @import("std");
const Vec3 = @import("vec.zig").Vec3;
const Probe = @This();

tris: usize = 0,
lo: f32 = std.math.inf(f32),
hi: f32 = -std.math.inf(f32),

pub fn band(p: *Probe, lo: [6]Vec3, hi: [6]Vec3, _: u32) void {
    p.see(12, &(lo ++ hi));
}

pub fn gradient(p: *Probe, lo: [6]Vec3, hi: [6]Vec3, _: u32, _: u32) void {
    p.band(lo, hi, 0);
}

pub fn fan(p: *Probe, apex: Vec3, ring: [6]Vec3, _: u32, _: bool) void {
    p.see(6, &(ring ++ .{apex}));
}

pub fn tri(p: *Probe, corners: [3]Vec3, _: u32) void {
    p.see(1, &corners);
}

fn see(p: *Probe, tris: usize, points: []const Vec3) void {
    p.tris += tris;
    for (points) |v| {
        p.lo = @min(p.lo, v.y);
        p.hi = @max(p.hi, v.y);
    }
}
