//! One kind of shroom: its shape and size at each `Age`, and where each
//! age may grow. A new species is a value of this type, a `Kind` and its
//! case in `of`; placement needs no other change. Only the steinsopp
//! (porcini) exists so far: one fat stem and a brown bun cap. The numbers
//! are the ones its three.js preview drew.
const std = @import("std");
const ground = @import("ground.zig");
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

pub fn of(kind: Kind) *const Species {
    return switch (kind) {
        .steinsopp => &steinsopp,
    };
}

pub fn shape(s: *const Species, age: Age) *const Shape {
    return s.ages.getPtrConst(age);
}

/// The steinsopp: club stem, bun cap, proportions changing with age.
pub const steinsopp: Species = .{
    .spread = 0.25,
    .shade = .{ 0.9, 1.06 },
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
            .odds = 0.1,
        },
    }),
};

comptime {
    // An adult's cap stops a standing player and not a crouching one; an
    // ancient's stops neither.
    const adult = steinsopp.ages.get(.adult);
    std.debug.assert(adult.underside.metres[0] >= adult.clearance and adult.raise_to < ground.head_height);
    const ancient = steinsopp.ages.get(.ancient);
    std.debug.assert(ancient.underside.metres[0] >= ancient.clearance);
}
