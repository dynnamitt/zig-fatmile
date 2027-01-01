//! Ink lines round silhouettes, drawn by `render/Ink.zig` from the depth
//! buffer. Its shader mirrors `edge`.
const std = @import("std");

/// Inked where `edge` is further than this from 0 (`inks`).
pub const edge_min: f32 = 0.05;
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
/// @returns {f32} the near side when above `edge_min`, the far side when
///   below `-edge_min`.
pub fn edge(a: f32, c: f32, b: f32) f32 {
    return 2 - c / a - c / b;
}

/// Whether the pixel at depth `c`, between `a` and `b`, is inked: on
/// either side of a silhouette, so the line shows against both.
/// @returns {bool} `edge` further than `edge_min` from 0.
pub fn inks(a: f32, c: f32, b: f32) bool {
    return @abs(edge(a, c, b)) > edge_min;
}

test "a plane never inks, however slanted" {
    // 1/z linear across the screen: z = 1/(u + k·x) at x = -1, 0, 1.
    for ([_]f32{ 0.001, 0.01, 0.1 }) |k| {
        const u: f32 = 0.2;
        try testing.expectApproxEqAbs(0, edge(1 / (u - k), 1 / u, 1 / (u + k)), 1e-4);
    }
}

test "both sides of a silhouette ink, and tell which they are" {
    try testing.expect(edge(10, 10, 100) > edge_min); // on the trunk, sky behind
    try testing.expect(edge(10, 100, 100) < -edge_min); // on the sky beside it
    try testing.expect(inks(10, 10, 11) and inks(10, 11, 11)); // a stone 10% in front of the ground
}

test "a slight crease doesn't ink" {
    try testing.expect(!inks(10, 10, 10.2));
}

const testing = std.testing;
