//! Where shrooms of one age grow and how often: the game's side of a species,
//! whose shapes are the `shroom` library's (`Species.Look`). `clearance`,
//! `raise_to` and `odds` are for the obstacles (`Shroom.isObstacle`): infants
//! are placed by cover, under no cap (`shrooms`).
const std = @import("std");
const shroom = @import("shroom");
const ground = @import("ground.zig");
const Vec3 = @import("geom").Vec3;
const Age = shroom.Species.Age;
const ShroomPool = @This();

/// Odds that a cell grows one, where the shroom noise is at its fullest
/// (level 1, `Fbm.level`).
odds: f32 = 0,
/// Steepest part it grows on, in degrees from level.
max_slope: f32,
/// How far the cap's underside stays above the ground under it, in metres.
clearance: f32 = 0,
/// Highest the underside may be raised to, in metres above the base, to
/// keep `clearance` over higher ground (the whole cap rises with it);
/// 0: never raised.
raise_to: f32 = 0,

pub fn of(kind: shroom.Species.Kind, age: Age) *const ShroomPool {
    return switch (kind) {
        .steinsopp => steinsopp.getPtrConst(age),
    };
}

/// Whether it grows on ground whose unit normal is `n`: no steeper than
/// `max_slope`.
pub fn grows(p: *const ShroomPool, n: Vec3) bool {
    return n.y >= @cos(std.math.degreesToRadians(p.max_slope));
}

const steinsopp: std.EnumArray(Age, ShroomPool) = .init(.{
    .infant = .{ .max_slope = 45 },
    .youth = .{
        .odds = 0.65,
        .max_slope = 20,
        // So a cap on a slope never cuts the uphill ground.
        .clearance = 0.05,
    },
    // The crouching player passes under its cap.
    .adult = .{
        .odds = 0.17,
        .max_slope = 8,
        .clearance = ground.crouch_head_height + 0.05,
        // Stays below a standing head.
        .raise_to = 1.35,
    },
    // The standing player walks under its cap.
    .ancient = .{
        .odds = 0.1,
        .max_slope = 8,
        .clearance = ground.head_height + 0.3,
        // Taller on a hillside, the cap clear of the slope above.
        .raise_to = 5.5,
    },
});

comptime {
    // An adult's cap stops a standing player and not a crouching one; an
    // ancient's stops neither.
    const looks = &shroom.Species.steinsopp.ages;
    const adult = steinsopp.get(.adult);
    std.debug.assert(looks.get(.adult).underside.metres[0] >= adult.clearance and adult.raise_to < ground.head_height);
    std.debug.assert(looks.get(.ancient).underside.metres[0] >= steinsopp.get(.ancient).clearance);
}
