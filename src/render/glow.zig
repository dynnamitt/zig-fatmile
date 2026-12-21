//! The glow of aligned ground, shared by the terrain (its aligned quads and
//! junctions) and the dig arrows' middle, so they pulse together.
const std = @import("std");
const glsl = @import("glsl.zig");

/// Aligned tris' colour × `1 + aligned_bright + aligned_pulse * sin(tau *
/// aligned_rate * t)`, `aligned_rate` in Hz; the lines over them stay.
const aligned_bright: f32 = 0.25;
const aligned_pulse: f32 = 0.15;
const aligned_rate: f64 = 1.0;

/// How much brighter aligned ground is now.
/// @returns {f32} the factor on its colour, pulsing round `1 + aligned_bright`.
pub fn aligned() f32 {
    return 1 + aligned_bright + aligned_pulse * @sin(std.math.tau * glsl.phase(aligned_rate));
}
