//! One kind of shroom: its proportions and colours at each `Age`. A new
//! species is a value of this type, a `Kind` and its case in `of`; where it
//! grows is the game's to say (`core.ShroomPool`). Only the steinsopp
//! (porcini) exists so far: one fat stem and a brown bun cap. The numbers
//! are the ones its three.js preview drew.
const std = @import("std");
const color = @import("geom").color;
const Species = @This();

/// Every species, for `Form.species`.
pub const Kind = enum { steinsopp };

/// The four ages, youngest first.
pub const Age = enum(u2) {
    infant,
    youth,
    adult,
    /// Tree-sized.
    ancient,
};

/// Where a cap's underside sits.
pub const Underside = union(enum) {
    /// A fraction of the top height.
    of_top: [2]f32,
    /// Metres above the base.
    metres: [2]f32,
};

/// The rings a shroom is drawn with (`mesh`), as fractions. A stem
/// ring is the stem's outline scaled (its widest, the bulge, is 1), a cap
/// ring the cap's hexagon scaled (the lip is 1). Stem rings stand at a
/// fraction of the underside's height; cap rings, and the neck, at a
/// fraction of the cap's height above the underside.
pub const Rings = struct {
    /// The stem's base ring.
    base: f32 = 0.86,
    /// Where the bulge stands.
    bulge_at: f32 = 0.25,
    /// The net band's lower ring, and where it stands.
    net: f32,
    net_at: f32 = 0.78,
    /// The neck ring, just inside the cap so no seam shows.
    neck: f32,
    neck_at: f32 = 0.06,
    /// The pore disc's rim, at the underside.
    pore: f32 = 0.84,
    /// The pore disc's middle, raised: it is a little concave.
    pore_mid: f32 = 0.06,
    /// The lip, the cap's widest.
    lip_at: f32 = 0.14,
    /// The bun's shoulder and crown: lower and wider as the cap flattens.
    shoulder: f32,
    shoulder_at: f32,
    crown: f32,
    crown_at: f32,
};

/// A cap's colours, from the top down.
pub const Colors = struct {
    cap: u32,
    /// The rim of the cap, paler.
    margin: u32,
    pores: u32,

    /// `cap` with its margin a little of the way to `margin_tan`.
    fn of(cap: u32, under: u32) Colors {
        return .{ .cap = cap, .margin = color.lerp(cap, margin_tan, 0.45), .pores = under };
    }
};

/// One age's proportions and colours. A shroom draws one size in `0..1`,
/// and each range here is read at that size, with a little `spread`
/// (`Form.Measures.draw`).
pub const Look = struct {
    /// Top of the cap above the base, in metres.
    top: [2]f32,
    /// The cap's reach (centre to corner of its regular hexagon), in metres.
    cap_reach: [2]f32,
    /// The cap's reach over the stem's.
    cap_per_stem: [2]f32,
    /// How far each stem corner's angle (radians) and distance (a fraction
    /// of the reach) stray from a regular hexagon's.
    stem_jitter: [2]f32,
    underside: Underside,
    rings: Rings,
    colors: Colors,
};

ages: std.EnumArray(Age, Look),
/// How far each measure strays from the shroom's one size draw.
spread: f32,
/// Light on a shroom, as a fraction: each differs a little.
shade: [2]f32,
/// The stem's colour, and its net band's under the cap, a little darker.
stem: u32,
net: u32,
/// How far up the stem, as a fraction of the underside's height, the
/// ground's colour fades into the stem's (`mesh`).
foot_at: f32,
/// The stem's foot is the ground under it lightened by this factor.
foot_light: f32,
/// A shroom's cap colours are scaled by its `Form.tone`, drawn in this
/// range, darkest first.
tone: [2]f32,
/// How much the tone leans dark on low ground and light on high: 0 none.
tone_bias: f32,

pub fn of(kind: Kind) *const Species {
    return switch (kind) {
        .steinsopp => &steinsopp,
    };
}

pub fn look(s: *const Species, age: Age) *const Look {
    return s.ages.getPtrConst(age);
}

/// A cap's tone for a shroom standing at `height`, a fraction (0..1) of the
/// terrain's height range, from a uniform draw `u` in `0..1`: the draw is
/// bent towards the dark end on low ground and the light end on high, so
/// either can grow anywhere, but dark caps fill the hollows.
pub fn capTone(s: *const Species, height: f32, u: f32) f32 {
    const bend = std.math.exp2(s.tone_bias * (1 - 2 * std.math.clamp(height, 0, 1)));
    return std.math.lerp(s.tone[0], s.tone[1], std.math.pow(f32, u, bend));
}

/// Caps, youngest age first: tan to deep umber, darker with age.
const caps = [4]u32{ 0xB59068FF, 0x8E5A34FF, 0x7A4426FF, 0x5E3220FF };
/// A cap's paler margin blends towards this tan.
const margin_tan: u32 = 0xC9A577FF;
/// The pores under a cap, youngest age first: cream, yellow, olive.
const pores = [4]u32{ 0xF0E8CCFF, 0xEDE3C0FF, 0xD8C060FF, 0x9A9A48FF };

/// The steinsopp: club stem, bun cap, proportions changing with age.
pub const steinsopp: Species = .{
    .spread = 0.25,
    .shade = .{ 0.9, 1.06 },
    .stem = 0xE8DCB8FF, // cream
    .net = 0xD2C196FF,
    .foot_at = 0.15,
    .foot_light = 1.12,
    .tone = .{ 0.82, 1.15 },
    .tone_bias = 1,
    .ages = .init(.{
        // A button, cap a little wider than its stem.
        .infant = .{
            .top = .{ 0.06, 0.25 },
            .cap_reach = .{ 0.04, 0.15 },
            .cap_per_stem = .{ 1.0, 1.15 },
            .stem_jitter = .{ 0.03, 0.02 },
            .underside = .{ .of_top = .{ 0.5, 0.58 } },
            // Drawn only at the far level: a straight stem and a tight bun.
            .rings = .{ .base = 1, .net = 0.8, .neck = 0.8, .pore_mid = 0.05, .lip_at = 0.2, .shoulder = 0.74, .shoulder_at = 0.78, .crown = 0.55, .crown_at = 0.9 },
            .colors = .of(caps[0], pores[0]),
        },
        .youth = .{
            .top = .{ 0.4, 0.9 },
            .cap_reach = .{ 0.25, 0.5 },
            .cap_per_stem = .{ 1.3, 1.6 },
            .stem_jitter = .{ 0.05, 0.04 },
            .underside = .{ .of_top = .{ 0.55, 0.62 } },
            .rings = .{ .net = 0.78, .neck = 0.71, .shoulder = 0.78, .shoulder_at = 0.72, .crown = 0.41, .crown_at = 0.95 },
            .colors = .of(caps[1], pores[1]),
        },
        .adult = .{
            .top = .{ 1.4, 1.8 },
            .cap_reach = .{ 0.9, 1.6 },
            .cap_per_stem = .{ 2, 2.5 },
            .stem_jitter = .{ 0.08, 0.07 },
            .underside = .{ .metres = .{ 1.05, 1.35 } },
            .rings = .{ .net = 0.76, .neck = 0.67, .shoulder = 0.82, .shoulder_at = 0.66, .crown = 0.45, .crown_at = 0.94 },
            .colors = .of(caps[2], pores[2]),
        },
        .ancient = .{
            .top = .{ 3, 5 },
            .cap_reach = .{ 2.5, 5.5 },
            .cap_per_stem = .{ 3, 4 },
            .stem_jitter = .{ 0.12, 0.1 },
            .underside = .{ .metres = .{ 2.3, 3.5 } },
            // Broad and flatter.
            .rings = .{ .net = 0.74, .neck = 0.64, .shoulder = 0.86, .shoulder_at = 0.6, .crown = 0.5, .crown_at = 0.92 },
            .colors = .of(caps[3], pores[3]),
        },
    }),
};

test "cap tones lean dark in the hollows, light on the crests, within their range" {
    const sp = Species.of(.steinsopp);
    var low: f32 = 0;
    var high: f32 = 0;
    const n = 64;
    for (0..n) |i| {
        const u = (@as(f32, @floatFromInt(i)) + 0.5) / n;
        const a = sp.capTone(0, u);
        const b = sp.capTone(1, u);
        // The same draw is darker low down than high up.
        try std.testing.expect(a <= b);
        for ([_]f32{ a, b }) |t| try std.testing.expect(t >= sp.tone[0] and t <= sp.tone[1]);
        low += a;
        high += b;
    }
    const mid = (sp.tone[0] + sp.tone[1]) / 2;
    try std.testing.expect(low / n < mid - 0.04 and high / n > mid + 0.04);
    // Halfway up, no lean.
    try std.testing.expectApproxEqAbs(mid, sp.capTone(0.5, 0.5), 1e-6);
}

comptime {
    // The stem's foot lies below the bulge, on the base-to-bulge line at
    // either level.
    for (std.enums.values(Age)) |age| std.debug.assert(steinsopp.foot_at < steinsopp.ages.get(age).rings.bulge_at);
}

const testing = std.testing;

test "colours: caps darken with age, pores turn from cream to olive, stems stay pale" {
    const sp = Species.of(.steinsopp);
    var last_cap: f32 = std.math.inf(f32);
    var last_pores: f32 = std.math.inf(f32);
    for (std.enums.values(Age)) |age| {
        const c = sp.look(age).colors;
        try testing.expect(color.luma(c.cap) < last_cap);
        try testing.expect(color.luma(c.pores) < last_pores);
        try testing.expect(color.luma(c.margin) > color.luma(c.cap));
        last_cap = color.luma(c.cap);
        last_pores = color.luma(c.pores);
    }
    try testing.expect(color.luma(sp.stem) > 175);
}
