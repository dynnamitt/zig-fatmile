//! What a mineral looks like: its colours, 0xRRGGBBAA, and how far they lean
//! to the ground's.
const color = @import("geom").color;
const Material = @This();

pub const Colors = struct {
    /// The wall round the base.
    side: u32,
    /// The bevel ring over it.
    bevel: u32,
    /// The flat top.
    top: u32,
};

colors: Colors,
/// How far the colours lean to the ground's at the rock's centre, so it sits
/// in the terrain under it.
ground_blend: f32,

/// Its colours on ground of colour `ground`.
pub fn on(m: Material, ground: u32) Colors {
    return .{
        .side = color.lerp(m.colors.side, ground, m.ground_blend),
        .bevel = color.lerp(m.colors.bevel, ground, m.ground_blend),
        .top = color.lerp(m.colors.top, ground, m.ground_blend),
    };
}
