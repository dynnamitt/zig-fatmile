//! Where the shrooms of one age grow and how often: the game's side of a species,
//! whose shapes are the `shroom` library's (`Species.Look`). This one is the
//! obstacles' (`Shroom.isObstacle`), which cells roll for; `Infants` stray round
//! them (`shrooms`). `Ages` is a species' whole set.
const std = @import("std");
const shroom = @import("shroom");
const ground = @import("ground.zig");
const Vec3 = @import("geom").Vec3;
const Age = shroom.Species.Age;
const ShroomPool = @This();

/// Odds that a cell grows one, where the shroom noise is at its fullest
/// (level 1, `Fbm.level`).
odds: f32,
/// Noise levels, mapped to `0..1` (`Fbm.level`): none below the first,
/// level 1 from the second. Above the stones', so patches are rarer.
levels: [2]f32 = patch_levels,
/// Steepest part it grows on, in degrees from level.
max_slope: f32,
/// How far the cap's underside stays above the ground under it, in metres.
clearance: f32,
/// Highest the underside may be raised to, in metres above the base, to
/// keep `clearance` over higher ground (the whole cap rises with it);
/// 0: never raised.
raise_to: f32 = 0,
/// Spots tried for one in a cell.
tries: u32 = 8,
/// One that doesn't fit is tried once more at this fraction of its size.
size_step: f32 = 0.6,

/// Past what these allow, an adult's cap may let a standing player by.
pub const ranges = .{
    .odds = [2]f32{ 0, 1 },
    .levels = [2]f32{ 0, 1 },
    .max_slope = [2]f32{ 0, 45 },
    .clearance = [2]f32{ 0, 3 },
    .raise_to = [2]f32{ 0, 8 },
    .tries = [2]f32{ 1, 32 },
    .size_step = [2]f32{ 0.1, 1 },
};
pub const brief = "Where shrooms of one age grow: odds per cell inside a patch, the noise levels patches lie between, slope in degrees, room under the cap in m";

/// Every obstacle age in the same patches.
const patch_levels: [2]f32 = .{ 0.55, 0.72 };

/// Infants: strays round each youth, adult and ancient (`shrooms`).
pub const Infants = struct {
    /// Most round one shroom, whatever its size; each draws `0..ring_max` alike.
    ring_max: u32 = 12,
    /// How far past the stem they scatter, in metres.
    ring_scatter: f32 = 0.8,
    max_slope: f32 = 45,
    /// How far their size leans small: the size draw is `u^small_bias`.
    small_bias: f32 = 1,
    size_step: f32 = 0.6,
    /// Most clear ground one keeps round it, in metres; each draws its own.
    max_margin: f32 = 0.08,

    pub const ranges = .{
        .ring_max = [2]f32{ 0, 24 },
        .ring_scatter = [2]f32{ 0, 4 },
        .max_slope = [2]f32{ 0, 80 },
        .small_bias = [2]f32{ 0.2, 5 },
        .size_step = [2]f32{ 0.1, 1 },
        .max_margin = [2]f32{ 0, 1 },
    };
    pub const brief = "Infant shrooms round each older one: how many at most, how far past its stem in m";
};

/// One species' pools, by age.
pub const Ages = struct {
    infant: Infants,
    youth: ShroomPool,
    adult: ShroomPool,
    ancient: ShroomPool,

    pub fn of(kind: shroom.Species.Kind) Ages {
        return switch (kind) {
            .steinsopp => steinsopp,
        };
    }

    /// The pool of `age`, one of the obstacles'.
    pub fn obstacle(a: *const Ages, age: Age) *const ShroomPool {
        return switch (age) {
            .infant => unreachable,
            .youth => &a.youth,
            .adult => &a.adult,
            .ancient => &a.ancient,
        };
    }

    /// Whether `age` grows on ground whose unit normal is `n`: no steeper than
    /// its `max_slope`.
    pub fn grows(a: *const Ages, age: Age, n: Vec3) bool {
        const max_slope = if (age == .infant) a.infant.max_slope else a.obstacle(age).max_slope;
        return n.y >= @cos(std.math.degreesToRadians(max_slope));
    }
};

const steinsopp: Ages = .{
    .infant = .{},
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
};

comptime {
    // An adult's cap stops a standing player and not a crouching one; an
    // ancient's stops neither.
    const looks = &shroom.Species.steinsopp.ages;
    std.debug.assert(looks.get(.adult).underside.metres[0] >= steinsopp.adult.clearance and steinsopp.adult.raise_to < ground.head_height);
    std.debug.assert(looks.get(.ancient).underside.metres[0] >= steinsopp.ancient.clearance);
}
