//! Colours as 0xRRGGBBAA, so modules that
//! never import raylib can still name them. web/shell.html repeats the first three.
const std = @import("std");

pub const background: u32 = 0x0E1414FF; // near-black teal
pub const teal: u32 = 0x2E7E7EFF;
pub const sand: u32 = 0xC8A878FF;

/// Partition lines between hexes; darker than the lowest, shaded ground
/// (`ground_stops[0]`), so lines show in the hollows too.
pub const line: u32 = 0x071816FF; // near-black teal
/// Partition lines on the ridges; the terrain shader blends from `line` by height.
pub const line_high: u32 = 0x7A3A1EFF; // deep copper

/// Sky straight up: deep dusk teal.
pub const sky_zenith: u32 = 0x173A48FF;
/// Sky halfway up the gradient: dusty mauve, so the haze doesn't turn grey
/// on its way to teal (the two are near complements).
pub const sky_mid: u32 = 0x8C7480FF;
/// Sky at the horizon: dusty peach haze. Distant terrain fades into it
/// (`sky.fog`), so it is also the fog colour.
pub const sky_horizon: u32 = 0xD9AB80FF;
/// The sun's disc and glow.
pub const sun: u32 = 0xFFF0D2FF; // warm white
/// The moon's crescent: decoration, it lights nothing.
pub const moon: u32 = 0xA8D8CEFF; // pale teal

/// Stones (`stone_mesh`): dusky plum basalt, dark against the sand and
/// warm against the teal hollows. Walls, then the bevel ring, then the top,
/// each a little lighter, so the top edge reads even out of the sun.
pub const stone_side: u32 = 0x3E3036FF;
pub const stone_bevel: u32 = 0x56454AFF;
pub const stone_top: u32 = 0x6E5C5CFF;

/// The shovel crosshair's ring: its handle's colour (the palest ground stop), `HANDLE` in
/// artwork/shovel-pointer.sh.
pub const crosshair: u32 = ground_stops[3];
/// The crosshair's hexagon while the shovel has no cell to dig.
pub const crosshair_idle: u32 = 0xFFFFFFFF;
/// The outline round the prop in focus.
pub const focus_outline: u32 = 0x000000FF;
/// The outline of a shovel that can't dig the cell under it.
pub const shovel_blocked: u32 = 0xD8322AFF; // signal red

/// Ground colour by height, low to high: teal hollows, sand slopes, pale crests.
pub const ground_stops = [_]u32{ 0x1E4A48FF, teal, sand, 0xE8DCB8FF };

/// Shrooms (`shroom_mesh`, the steinsopp): a stem of the palest ground
/// stop, its net band under the cap a little darker.
pub const shroom_stem: u32 = ground_stops[3];
pub const shroom_net: u32 = 0xD2C196FF;
/// Caps, youngest age first: tan to deep umber, darker with age, kept off
/// the ground's copper lines (`line_high`).
pub const shroom_caps = [4]u32{ 0xB59068FF, 0x8E5A34FF, 0x7A4426FF, 0x5E3220FF };
/// A cap's paler margin blends towards this tan.
pub const shroom_margin: u32 = 0xC9A577FF;
/// The pores under a cap, youngest age first: cream, yellow, olive.
pub const shroom_pores = [4]u32{ 0xF0E8CCFF, 0xEDE3C0FF, 0xD8C060FF, 0x9A9A48FF };

/// Trees (`tree_mesh`), by `TreeShape.Species`: the pine, the broadleaf.
/// Bark a shade off the stones' plum; needles deep green, leaves rust.
pub const tree_bark = [2]u32{ 0x6B4636FF, 0x77685EFF };
pub const tree_leaves: u32 = 0xB8632EFF; // the broadleaf's
/// The pine's needles by age in years: new, grown, old; then those about to drop.
pub const needles = [3]u32{ 0x7DA35CFF, 0x2F5B43FF, 0xC29A3AFF };
pub const needle_dying: u32 = 0xA5432BFF;

/// Ground colour at `t` = height / max height (clamped to 0..1).
pub fn ground(t: f32) u32 {
    const last: f32 = @floatFromInt(ground_stops.len - 1);
    const x = std.math.clamp(t, 0, 1) * last;
    const i: usize = @intFromFloat(@min(@floor(x), last - 1));
    return lerp(ground_stops[i], ground_stops[i + 1], x - @as(f32, @floatFromInt(i)));
}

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
    const r: f32 = @floatFromInt((c >> 24) & 0xFF);
    const g: f32 = @floatFromInt((c >> 16) & 0xFF);
    const b: f32 = @floatFromInt((c >> 8) & 0xFF);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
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

const testing = std.testing;

test "lerp blends each channel" {
    try testing.expectEqual(0x000000FF, lerp(0x000000FF, 0xFFFFFFFF, 0));
    try testing.expectEqual(0xFFFFFFFF, lerp(0x000000FF, 0xFFFFFFFF, 1));
    try testing.expectEqual(0x808080FF, lerp(0x000000FF, 0xFFFFFFFF, 0.5));
}

test "ground runs through the stops and clamps" {
    try testing.expectEqual(ground_stops[0], ground(-1));
    try testing.expectEqual(ground_stops[0], ground(0));
    try testing.expectEqual(teal, ground(1.0 / 3.0));
    try testing.expectEqual(ground_stops[3], ground(1));
    try testing.expectEqual(ground_stops[3], ground(7));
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
