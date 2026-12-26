//! One class of rock: the shapes it breaks into and what it looks like. A new
//! one is a value of this type, a `Kind` and its case in `minerals`.
const Material = @import("Material.zig");

/// Most a rock is stretched along one axis before it's scaled to its reach.
max_stretch: f32,
/// Top height, as a fraction of the reach.
height: [2]f32,
/// Top outline, as a fraction of the base's.
inset: [2]f32,
/// Light on a rock, as a fraction: each differs a little.
shade: [2]f32,
material: Material,
