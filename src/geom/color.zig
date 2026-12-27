//! Maths on colours as 0xRRGGBBAA.
const std = @import("std");

/// Per-channel blend: `a` at 0, `b` at 1.
pub fn lerp(a: u32, b: u32, t: f32) u32 {
    var out: u32 = 0;
    inline for (.{ 24, 16, 8, 0 }) |shift| {
        const ca: f32 = @floatFromInt((a >> shift) & 0xFF);
        const cb: f32 = @floatFromInt((b >> shift) & 0xFF);
        const c: u32 = @intFromFloat(@round(std.math.lerp(ca, cb, t)));
        out |= c << shift;
    }
    return out;
}

/// Relative luminance of `c`'s RGB (Rec. 709 weights, no gamma), 0..255.
pub fn luma(c: u32) f32 {
    const r, const g, const b = rgb(c);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// `c`'s channels, each 0..255.
pub fn rgb(c: u32) [3]f32 {
    return .{ @floatFromInt(c >> 24), @floatFromInt((c >> 16) & 0xFF), @floatFromInt((c >> 8) & 0xFF) };
}

/// `c` with its RGB scaled by `k` (0..1); alpha kept.
pub fn shade(c: u32, k: f32) u32 {
    return scale(c, @min(k, 1));
}

/// `c` with its RGB scaled by `k` (0 or more), each channel stopping at
/// full; alpha kept. Above 1 it lightens.
pub fn scale(c: u32, k: f32) u32 {
    var out: u32 = c & 0xFF;
    inline for (.{ 24, 16, 8 }) |shift| {
        const ch: f32 = @floatFromInt((c >> shift) & 0xFF);
        const v: u32 = @intFromFloat(@round(@min(255, ch * @max(0, k))));
        out |= v << shift;
    }
    return out;
}

/// How different two colours look: their distance in CIELAB, where about 2 is
/// the least one sees side by side.
pub fn difference(a: u32, b: u32) f32 {
    const p = lab(a);
    const q = lab(b);
    return @sqrt((p[0] - q[0]) * (p[0] - q[0]) + (p[1] - q[1]) * (p[1] - q[1]) + (p[2] - q[2]) * (p[2] - q[2]));
}

/// `c` in CIELAB, as an sRGB colour under daylight.
fn lab(c: u32) [3]f32 {
    var l: [3]f32 = undefined;
    for (rgb(c), &l) |v, *o| o.* = if (v <= 10) v / 255 / 12.92 else std.math.pow(f32, (v / 255 + 0.055) / 1.055, 2.4);
    const x = root((0.4124 * l[0] + 0.3576 * l[1] + 0.1805 * l[2]) / 0.95047);
    const y = root(0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]);
    const z = root((0.0193 * l[0] + 0.1192 * l[1] + 0.9505 * l[2]) / 1.08883);
    return .{ 116 * y - 16, 500 * (x - y), 200 * (y - z) };
}

/// CIELAB's cube root, straight near 0.
fn root(t: f32) f32 {
    return if (t > 0.008856) std.math.cbrt(t) else 7.787 * t + 16.0 / 116.0;
}

const testing = std.testing;

test "lerp blends each channel" {
    try testing.expectEqual(0x000000FF, lerp(0x000000FF, 0xFFFFFFFF, 0));
    try testing.expectEqual(0xFFFFFFFF, lerp(0x000000FF, 0xFFFFFFFF, 1));
    try testing.expectEqual(0x808080FF, lerp(0x000000FF, 0xFFFFFFFF, 0.5));
}

test "luma weighs green most, ignores alpha" {
    try testing.expectEqual(0, luma(0x000000FF));
    try testing.expectApproxEqAbs(255, luma(0xFFFFFF00), 1e-3);
    try testing.expect(luma(0x00FF00FF) > luma(0xFF0000FF));
}

test "scale lightens and darkens RGB, stopping at full, keeps alpha" {
    try testing.expectEqual(0x404020FF, scale(0x808040FF, 0.5));
    try testing.expectEqual(0xC0FF6080, scale(0x80C04080, 1.5));
    try testing.expectEqual(0x00000012, scale(0xFFFFFF12, -1));
}

test "shade darkens RGB, keeps alpha" {
    try testing.expectEqual(0x404020FF, shade(0x808040FF, 0.5));
    try testing.expectEqual(0x000000FF, shade(0xFFFFFFFF, 0));
    try testing.expectEqual(0x12345678, shade(0x12345678, 1));
}

test "difference: none between equals, 100 from black to white, hues count" {
    try testing.expectEqual(0, difference(0x3E3036FF, 0x3E3036FF));
    try testing.expectApproxEqAbs(100, difference(0x000000FF, 0xFFFFFFFF), 0.1);
    try testing.expect(difference(0xC04040FF, 0x40C040FF) > 50);
}
