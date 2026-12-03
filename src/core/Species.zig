//! One kind of shroom: its shape and size at each `Age`, and where each
//! age may grow. A new species is a value of this type, a `Kind` and its
//! case in `of`; placement needs no other change. Only the steinsopp
//! (porcini) exists so far: one fat stem and a brown bun cap. The numbers
//! are the ones its three.js preview drew.
const std = @import("std");
const ground = @import("ground.zig");
const palette = @import("palette.zig");
const Vec3 = @import("vec.zig").Vec3;
const Species = @This();

/// Every species, for `Shroom.species`.
pub const Kind = enum { steinsopp };

/// The four ages, youngest first.
pub const Age = enum(u2) {
    /// Walked over, like stones.
    infant,
    /// An obstacle; jumped over later.
    youth,
    /// Cap at crouch height.
    adult,
    /// Tree-sized: walked under.
    ancient,
};

/// Where a cap's underside sits.
pub const Underside = union(enum) {
    /// A fraction of the top height.
    of_top: [2]f32,
    /// Metres above the base.
    metres: [2]f32,
};

/// The rings a shroom is drawn with (`shroom_mesh`), as fractions. A stem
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

    /// `cap` with its margin a little of the way to `palette.shroom_margin`.
    fn of(cap: u32, pores: u32) Colors {
        return .{ .cap = cap, .margin = palette.lerp(cap, palette.shroom_margin, 0.45), .pores = pores };
    }
};

/// One age's sizes and where it grows. A shroom draws one size in `0..1`,
/// and each range here is read at that size, with a little `spread`.
/// `clearance`, `raise_to` and `odds` are for the big ages: infants are
/// placed by cover, under no cap (`shrooms`).
pub const Shape = struct {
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
    /// How far the cap's underside stays above the ground under it, in metres.
    clearance: f32,
    /// Highest the underside may be raised to, in metres above the base, to
    /// keep `clearance` over higher ground (the whole cap rises with it);
    /// 0: never raised.
    raise_to: f32,
    /// Steepest part it grows on, in degrees from level.
    max_slope: f32,
    rings: Rings,
    colors: Colors,
    /// Odds that a cell grows one, where the shroom noise is at its fullest
    /// (level 1, `Fbm.level`).
    odds: f32,

    /// Whether it grows on ground whose unit normal is `n`: no steeper than
    /// `max_slope`.
    pub fn grows(sh: *const Shape, n: Vec3) bool {
        return n.y >= @cos(std.math.degreesToRadians(sh.max_slope));
    }
};

ages: std.EnumArray(Age, Shape),
/// How far each measure strays from the shroom's one size draw.
spread: f32,
/// Light on a shroom, as a fraction: each differs a little.
shade: [2]f32,
/// The stem's colour, and its net band's under the cap.
stem: u32,
net: u32,
/// How far up the stem, as a fraction of the underside's height, the
/// ground's colour fades into the stem's (`shroom_mesh`).
foot_at: f32,
/// The stem's foot is the ground under it lightened by this factor.
foot_light: f32,
/// A shroom's cap colours are scaled by its `Shroom.tone`, drawn in this
/// range, darkest first.
tone: [2]f32,
/// How much the tone leans dark on low ground and light on high: 0 none.
tone_bias: f32,

pub fn of(kind: Kind) *const Species {
    return switch (kind) {
        .steinsopp => &steinsopp,
    };
}

pub fn shape(s: *const Species, age: Age) *const Shape {
    return s.ages.getPtrConst(age);
}

/// A cap's tone for a shroom standing at `height`, a fraction (0..1) of the
/// terrain's height range, from a uniform draw `u` in `0..1`: the draw is
/// bent towards the dark end on low ground and the light end on high, so
/// either can grow anywhere, but dark caps fill the hollows.
pub fn capTone(s: *const Species, height: f32, u: f32) f32 {
    return leanTone(s.tone, s.tone_bias, height, u);
}

/// A tone in `range` from a uniform draw `u` in `0..1`, bent by `bias`
/// towards the dark end at `height` 0 and the light end at 1 (a fraction of
/// the terrain's height range); 0 no lean. Cap tones and tree tones share it.
/// @param range {[2]f32} darkest and lightest tone.
/// @param bias {f32} how much the tone leans by height.
/// @param height {f32} the prop's base height as a fraction, clamped to 0..1.
/// @param u {f32} a uniform draw in 0..1.
/// @returns {f32} the tone.
pub fn leanTone(range: [2]f32, bias: f32, height: f32, u: f32) f32 {
    const bend = std.math.exp2(bias * (1 - 2 * std.math.clamp(height, 0, 1)));
    return std.math.lerp(range[0], range[1], std.math.pow(f32, u, bend));
}

/// The steinsopp: club stem, bun cap, proportions changing with age.
pub const steinsopp: Species = .{
    .spread = 0.25,
    .shade = .{ 0.9, 1.06 },
    .stem = palette.shroom_stem,
    .net = palette.shroom_net,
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
            .clearance = 0,
            .raise_to = 0,
            .max_slope = 45,
            // Drawn only at the far level: a straight stem and a tight bun.
            .rings = .{ .base = 1, .net = 0.8, .neck = 0.8, .pore_mid = 0.05, .lip_at = 0.2, .shoulder = 0.74, .shoulder_at = 0.78, .crown = 0.55, .crown_at = 0.9 },
            .colors = .of(palette.shroom_caps[0], palette.shroom_pores[0]),
            .odds = 0,
        },
        .youth = .{
            .top = .{ 0.4, 0.9 },
            .cap_reach = .{ 0.25, 0.5 },
            .cap_per_stem = .{ 1.3, 1.6 },
            .stem_jitter = .{ 0.05, 0.04 },
            .underside = .{ .of_top = .{ 0.55, 0.62 } },
            // So a cap on a slope never cuts the uphill ground.
            .clearance = 0.05,
            .raise_to = 0,
            .max_slope = 20,
            .rings = .{ .net = 0.78, .neck = 0.71, .shoulder = 0.78, .shoulder_at = 0.72, .crown = 0.41, .crown_at = 0.95 },
            .colors = .of(palette.shroom_caps[1], palette.shroom_pores[1]),
            .odds = 0.65,
        },
        // The crouching player passes under its cap.
        .adult = .{
            .top = .{ 1.4, 1.8 },
            .cap_reach = .{ 0.9, 1.6 },
            .cap_per_stem = .{ 2, 2.5 },
            .stem_jitter = .{ 0.08, 0.07 },
            .underside = .{ .metres = .{ 1.05, 1.35 } },
            .clearance = ground.crouch_head_height + 0.05,
            // Stays below a standing head.
            .raise_to = 1.35,
            .max_slope = 8,
            .rings = .{ .net = 0.76, .neck = 0.67, .shoulder = 0.82, .shoulder_at = 0.66, .crown = 0.45, .crown_at = 0.94 },
            .colors = .of(palette.shroom_caps[2], palette.shroom_pores[2]),
            .odds = 0.17,
        },
        // The standing player walks under its cap.
        .ancient = .{
            .top = .{ 3, 5 },
            .cap_reach = .{ 2.5, 5.5 },
            .cap_per_stem = .{ 3, 4 },
            .stem_jitter = .{ 0.12, 0.1 },
            .underside = .{ .metres = .{ 2.3, 3.5 } },
            .clearance = ground.head_height + 0.3,
            // Taller on a hillside, the cap clear of the slope above.
            .raise_to = 5.5,
            .max_slope = 8,
            // Broad and flatter.
            .rings = .{ .net = 0.74, .neck = 0.64, .shoulder = 0.86, .shoulder_at = 0.6, .crown = 0.5, .crown_at = 0.92 },
            .colors = .of(palette.shroom_caps[3], palette.shroom_pores[3]),
            .odds = 0.1,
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
    // An adult's cap stops a standing player and not a crouching one; an
    // ancient's stops neither.
    const adult = steinsopp.ages.get(.adult);
    std.debug.assert(adult.underside.metres[0] >= adult.clearance and adult.raise_to < ground.head_height);
    const ancient = steinsopp.ages.get(.ancient);
    std.debug.assert(ancient.underside.metres[0] >= ancient.clearance);
    // The stem's foot lies below the bulge, on the base-to-bulge line at
    // either level.
    for (std.enums.values(Age)) |age| std.debug.assert(steinsopp.foot_at < steinsopp.ages.get(age).rings.bulge_at);
}
