//! One class of rock: its name, the shapes it breaks into and what it looks like. A new
//! one is a value of this type, a `Kind` and its case in `minerals`; its shapes
//! are the common ones unless it says otherwise.
const Material = @import("Material.zig");

/// As the player reads it, mid-sentence.
name: [:0]const u8,
/// Most a rock is stretched along one axis before it's scaled to its reach.
max_stretch: f32 = 1.6,
/// Top height, as a fraction of the reach.
height: [2]f32 = .{ 0.35, 0.7 },
/// Top outline, as a fraction of the base's.
inset: [2]f32 = .{ 0.55, 0.75 },
/// Light on a rock, as a fraction: each differs a little.
shade: [2]f32 = .{ 0.85, 1 },
material: Material,
