//! What a mineral looks like: its colours, 0xRRGGBBAA, and how far they lean
//! to the ground's.
const color = @import("geom").color;
const Material = @This();

/// The wall round the base.
side: u32,
/// The bevel ring over it.
bevel: u32,
/// The flat top.
top: u32,
/// How far the colours lean to the ground's at the rock's centre, so it sits
/// in the terrain under it.
ground_blend: f32,

/// Its colours on ground of colour `ground`.
pub fn on(m: Material, ground: u32) Material {
    var out = m;
    inline for (.{ "side", "bevel", "top" }) |f| @field(out, f) = color.lerp(@field(m, f), ground, m.ground_blend);
    return out;
}
