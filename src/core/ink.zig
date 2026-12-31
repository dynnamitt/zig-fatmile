//! Ink lines round silhouettes, drawn by `render/Ink.zig` from the depth
//! buffer. Its shader mirrors `edge`.
const std = @import("std");

/// Inked where `edge` exceeds this.
pub const edge_min: f32 = 0.3;
/// Line width in pixels: `near_px` at the eye, thinning to `far_px` at
/// `thin_to` metres.
pub const near_px: f32 = 2;
pub const far_px: f32 = 1;
pub const thin_to: f32 = 30;
/// Ink is the colour under it times this.
pub const shade: f32 = 0.3;

/// How much a pixel stands in front of its neighbours on one screen axis,
/// from the linear view depths left of it (`a`), at it (`c`) and right of it
/// (`b`). 1/depth is linear across the screen on any plane, so a plane gives
/// 0 at any slant; the near side of a silhouette gives up to 2, the far side
/// less than 0.
/// @param a {f32} depth of the sample on one side, > 0.
/// @param c {f32} depth at the pixel, > 0.
/// @param b {f32} depth of the sample on the other side, > 0.
/// @returns {f32} inked when above `edge_min`.
pub fn edge(a: f32, c: f32, b: f32) f32 {
    return 2 - c / a - c / b;
}

test "a plane never inks, however slanted" {
    // 1/z linear across the screen: z = 1/(u + k·x) at x = -1, 0, 1.
    for ([_]f32{ 0.001, 0.01, 0.1 }) |k| {
        const u: f32 = 0.2;
        try testing.expectApproxEqAbs(0, edge(1 / (u - k), 1 / u, 1 / (u + k)), 1e-4);
    }
}

test "the near side of a silhouette inks, the far side doesn't" {
    try testing.expect(edge(10, 10, 100) > edge_min); // on the trunk, sky behind
    try testing.expect(edge(10, 100, 100) < 0); // on the sky beside it
    try testing.expect(edge(10, 10, 10.5) < edge_min); // a slight crease
}

const testing = std.testing;
