//! Colours as 0xRRGGBBAA, so modules that
//! never import raylib can still name them. web/shell.html repeats the first three.
const std = @import("std");
const Biome = @import("Biomes.zig").Biome;
const Species = @import("TreeShape.zig").Species;

pub const background: u32 = 0x0E1414FF; // near-black teal
pub const teal: u32 = 0x2E7E7EFF; // the page's alone
pub const sand: u32 = 0xC8A878FF;
/// Palest sand: the shovel's handle, shroom stems.
pub const cream: u32 = 0xE8DCB8FF;

/// Partition lines between hexes; darker than any biome's lowest, shaded
/// ground (`ground_ramps`), so lines show in the hollows too. On the ridges
/// the terrain shader turns them to a darker shade of the ground they lie on.
pub const line: u32 = 0x071816FF; // near-black teal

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

/// Stones (`stone_mesh`): dusky plum basalt, darker than any biome's ground
/// but the lowest. Walls, then the bevel ring, then the top, each a little
/// lighter, so the top edge reads even out of the sun.
pub const stone_side: u32 = 0x3E3036FF;
pub const stone_bevel: u32 = 0x56454AFF;
pub const stone_top: u32 = 0x6E5C5CFF;

/// The shovel crosshair's ring: its handle's colour, `HANDLE` in
/// artwork/shovel-pointer.sh.
pub const crosshair: u32 = cream;
/// The crosshair's hexagon while the shovel has no cell to dig.
pub const crosshair_idle: u32 = 0xFFFFFFFF;
/// The outline round the prop in focus.
pub const focus_outline: u32 = 0x000000FF;
/// The outline of a shovel that can't dig the cell under it.
pub const shovel_blocked: u32 = 0xD8322AFF; // signal red

/// Ground colour by height, low to high, per biome: one hue all the way, from
/// a mid-dark that already shows it to a pale crest.
pub const ground_ramps = std.enums.EnumArray(Biome, [3]u32).init(.{
    .blue = .{ 0x26426EFF, 0x547EBEFF, 0xCCDAF0FF },
    .purple = .{ 0x503662FF, 0x8E68A8FF, 0xE0D2EAFF },
    .red = .{ 0x7A3428FF, 0xC0604EFF, 0xF0D0CAFF },
    .yellow = .{ 0x7A6038FF, sand, 0xF0E0C8FF },
    .cyan = .{ 0x245E5EFF, 0x4FA0A0FF, 0xC4E4E4FF },
});

/// Shrooms (`shroom_mesh`, the steinsopp): a cream stem, its net band under the cap a little darker.
pub const shroom_stem: u32 = cream;
pub const shroom_net: u32 = 0xD2C196FF;
/// Caps, youngest age first: tan to deep umber, darker with age.
pub const shroom_caps = [4]u32{ 0xB59068FF, 0x8E5A34FF, 0x7A4426FF, 0x5E3220FF };
/// A cap's paler margin blends towards this tan.
pub const shroom_margin: u32 = 0xC9A577FF;
/// The pores under a cap, youngest age first: cream, yellow, olive.
pub const shroom_pores = [4]u32{ 0xF0E8CCFF, 0xEDE3C0FF, 0xD8C060FF, 0x9A9A48FF };

/// Trees and young plants (`tree_mesh`), by `TreeShape.Species`: the pine, the
/// broadleaf, then the undergrowth. Bark a shade off the stones' plum, the
/// herbs' stalks green; needles deep green, the broadleaf's leaves rust.
pub const tree_bark: std.EnumArray(Species, u32) = .init(.{
    .pine = 0x6B4636FF,
    .broadleaf = 0x77685EFF,
    .young_pine = 0x7A5240FF,
    .crooked_pine = 0x6B4636FF,
    .juniper = 0x7B5A48FF,
    .creeper = 0x7B5A48FF,
    .sapling = 0x84756AFF,
    .whip = 0x8C6A5AFF,
    .bush = 0x6E5A50FF,
    .willow = 0x9A6B4AFF,
    .herb = 0x7E9150FF,
    .tuft = 0x6F8F5CFF,
});
/// Leaves by species; the others have needles.
pub const leaves: std.EnumArray(Species, u32) = .initDefault(0, .{
    .broadleaf = 0xB8632EFF,
    .sapling = 0xD08A3CFF,
    .whip = 0xC4573AFF,
    .bush = 0x8E8B3CFF,
    .willow = 0x93A568FF,
    .herb = 0xA64F73FF,
    .tuft = 0x3F9080FF,
});
/// All pines' and junipers' needles by age in years: new, grown, old; then those about to drop.
pub const needles = [3]u32{ 0x7DA35CFF, 0x2F5B43FF, 0xC29A3AFF };
pub const needle_dying: u32 = 0xA5432BFF;

/// `biome`'s ground colour at `t` = height / max height (clamped to 0..1).
/// It runs through the ramp by the square root of `t`, so faster down low:
/// the plains, a ninth of the height, get a third of it.
pub fn ground(biome: Biome, t: f32) u32 {
    const stops = ground_ramps.get(biome);
    const last: f32 = @floatFromInt(stops.len - 1);
    const x = @sqrt(std.math.clamp(t, 0, 1)) * last;
    const i: usize = @intFromFloat(@min(@floor(x), last - 1));
    return lerp(stops[i], stops[i + 1], x - @as(f32, @floatFromInt(i)));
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
    const r, const g, const b = rgb(c);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// `c`'s channels, each 0..255.
fn rgb(c: u32) [3]f32 {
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

const testing = std.testing;

test "lerp blends each channel" {
    try testing.expectEqual(0x000000FF, lerp(0x000000FF, 0xFFFFFFFF, 0));
    try testing.expectEqual(0xFFFFFFFF, lerp(0x000000FF, 0xFFFFFFFF, 1));
    try testing.expectEqual(0x808080FF, lerp(0x000000FF, 0xFFFFFFFF, 0.5));
}

test "ground runs through the biome's ramp and clamps" {
    for (std.enums.values(Biome)) |b| {
        const stops = ground_ramps.get(b);
        try testing.expectEqual(stops[0], ground(b, -1));
        try testing.expectEqual(stops[0], ground(b, 0));
        try testing.expectEqual(stops[1], ground(b, 0.25)); // √0.25: halfway
        try testing.expectEqual(stops[2], ground(b, 1));
        try testing.expectEqual(stops[2], ground(b, 7));
    }
}

/// `c`'s hue in degrees; it must have one.
fn hue(c: u32) f32 {
    const r, const g, const b = rgb(c);
    const hi = @max(r, g, b);
    const chroma = hi - @min(r, g, b);
    std.debug.assert(chroma > 0);
    const sixth = if (hi == r) (g - b) / chroma else if (hi == g) 2 + (b - r) / chroma else 4 + (r - g) / chroma;
    return @mod(60 * sixth, 360);
}

test "height keeps a biome's hue and only lightens it; biomes' hues lie apart" {
    var hues: [std.enums.values(Biome).len]f32 = undefined;
    for (std.enums.values(Biome), &hues) |b, *own| {
        own.* = hue(ground(b, 0));
        var below: f32 = 0;
        for (0..101) |i| {
            const c = ground(b, @as(f32, @floatFromInt(i)) / 100);
            try testing.expectApproxEqAbs(own.*, hue(c), 4);
            try testing.expect(luma(c) > below);
            below = luma(c);
        }
    }
    for (hues, 0..) |a, i| for (hues[i + 1 ..]) |b| {
        const d = @abs(a - b);
        try testing.expect(@min(d, 360 - d) > 25);
    };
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
