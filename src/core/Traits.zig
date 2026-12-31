//! What sets a biome apart: how much of each kind of prop its ground carries, how
//! widely it is spread, which minerals its stones are, and how its trees grow. A
//! trait only changes the world's own numbers (`Params`), by a factor or a shift,
//! and never repeats them; the default is neutral, the world as those numbers have
//! it. Each biome has two to four `extremes`, none shared by another, and leaves
//! the rest alone, so you can tell where you are by more than the ground's colour.
//!
//! The shrooms' traits go by age, not by species, so they hold for every species
//! there will be. Which species a biome favours is then one more field, by name,
//! as `Stones.minerals` is for minerals.
//!
//! Each part is a component of its own in the ECS (`game.params`), so a biome can
//! have its own stones and still inherit the rest. Its `ranges` are the least and
//! most a value may be (`game.tunable`), its `brief` a line for the Explorer.
const std = @import("std");
const Biomes = @import("Biomes.zig");
const Hex = @import("Hex.zig");
const Rng = @import("geom").Rng;
const TreeShape = @import("TreeShape.zig");
const world = @import("world.zig");
const minerals = @import("rock").minerals;
const Age = @import("shroom").Species.Age;
const Biome = Biomes.Biome;
const Traits = @This();

stones: Stones = .{},
shroom_infant: ShroomInfant = .{},
shroom_youth: ShroomYouth = .{},
shroom_adult: ShroomAdult = .{},
shroom_ancient: ShroomAncient = .{},
young_trees: YoungTrees = .{},
tree_growth: TreeGrowth = .{},
/// What its trees' poses are drawn from; null leaves them as their seeds have them.
tree_pose: ?TreePose = null,

pub const Stones = struct {
    /// Times how much of the ground they cover (`stones.Pool.max_cover`). Below 1
    /// it thins the thick of a cluster only, as a part with any cover gets one
    /// stone at least: a `spread` below 0 is what bares the ground, or 0 here.
    amount: f32 = 1,
    /// How far they spread past their clusters (`widened`).
    spread: f32 = 0,
    /// Times each stone's reach (`stones.Pool.min_reach` and `max_reach`).
    size: f32 = 1,
    /// Times each mineral's share (`stones.Pool.minerals`): a rare one can take over.
    minerals: std.enums.EnumFieldStruct(minerals.Kind, f32, 1) = .{},

    pub const ranges = .{ .amount = amounts, .spread = spreads, .size = [2]f32{ 0.25, 2 }, .minerals = [2]f32{ 0, 100 } };
    pub const brief = "Stones: amount x the pool's max_cover, spread shifts its noise levels, size x its reach, minerals x its shares";
};

pub const ShroomInfant = struct {
    /// Times the most round one shroom (`ShroomPool.Infants.ring_max`, rounded).
    amount: f32 = 1,
    /// Metres added to how far they scatter (`ShroomPool.Infants.ring_scatter`).
    spread: f32 = 0,

    pub const ranges = .{ .amount = [2]f32{ 0, 6 }, .spread = [2]f32{ -0.8, 3 } };
    pub const brief = "Infant shrooms: amount x the pool's ring_max, spread m added to its ring_scatter";
};

pub const ShroomYouth = struct {
    /// Times the odds that a cell grows one (`ShroomPool.odds`). They are high
    /// already: from about 1.5 on it gains no more inside a patch.
    amount: f32 = 1,
    spread: f32 = 0,

    pub const ranges = patches;
    pub const brief = "Youth shrooms: amount x the pool's odds, spread shifts its noise levels";
};

pub const ShroomAdult = struct {
    amount: f32 = 1,
    spread: f32 = 0,

    pub const ranges = patches;
    pub const brief = "Adult shrooms: amount x the pool's odds, spread shifts its noise levels";
};

pub const ShroomAncient = struct {
    /// 0 gives none. Upwards the effect fades: a cap of up to 5.5 m needs a
    /// level spot well inside its chunk.
    amount: f32 = 1,
    spread: f32 = 0,

    pub const ranges = patches;
    pub const brief = "Ancient shrooms: amount x the pool's odds, spread shifts its noise levels";
};

pub const YoungTrees = struct {
    /// Times the plants a tree draws (`undergrowth.Pool.companions`), rounded.
    amount: f32 = 1,
    /// Metres added to their distance from the trunk, which stays within
    /// `undergrowth.farthest`.
    spread: f32 = 0,

    pub const ranges = .{ .amount = [2]f32{ 0, 6 }, .spread = [2]f32{ -10, 13 } };
    pub const brief = "Young trees: amount x the plants a tree draws, spread is metres added to their distance from the trunk";
};

pub const TreeGrowth = struct {
    /// How big a tree is next to the one its cell would grow in a neutral biome.
    size: f32 = 1,
    /// How much air is under its branches at least, as a share of the walker's
    /// height; less than 1 lets it wade through them, slower (`Brush`).
    air: f32 = 1,

    pub const ranges = .{ .size = [2]f32{ 0.1, 1 }, .air = [2]f32{ 0.05, 1 } };
    pub const brief = "Trees: size x the one the cell would grow, air under the branches x the walker's height";
};

/// The ranges its trees' poses (`TreeShape.Pose`) are drawn from.
pub const TreePose = struct {
    /// Times the gravity its seed draws (0.1–0.3), from the least to the most: 1
    /// as the seed has it, more hangs the branches, below 0 lifts them. Flora
    /// stops at a gravity of -0.5 and 1.5.
    droop: [2]f32 = .{ 1, 1 },
    /// How far the trunk leans, in degrees.
    lean: [2]f32 = .{ 0, 0 },
    /// How far it bends, in degrees, to either side first, and in how many bends.
    bend: [2]f32 = .{ 0, 0 },
    bends: [2]f32 = .{ 2, 2 },

    pub const ranges = .{ .droop = [2]f32{ -5, 15 }, .lean = [2]f32{ 0, 45 }, .bend = [2]f32{ 0, 180 }, .bends = [2]f32{ 0.5, 8 } };
    pub const brief = "Trees' poses, each drawn between two values: droop x gravity, lean and bend in degrees, number of bends";

    /// Draws one tree's pose, or null for none.
    /// @param given_up {f32} how far to go back to the plain tree, `0..1`, for a
    ///   cell where nothing fits otherwise.
    pub fn draw(from: TreePose, rng: *Rng, given_up: f32) ?TreeShape.Pose {
        if (given_up >= 1) return null;
        const side: f32 = if (rng.unit() < 0.5) -1 else 1;
        return .{
            .droop = std.math.lerp(rng.range(from.droop), 1, given_up),
            .lean = std.math.lerp(rng.range(from.lean), 0, given_up),
            .bend = std.math.lerp(side * rng.range(from.bend), 0, given_up),
            .bends = rng.range(from.bends),
        };
    }
};

const amounts: [2]f32 = .{ 0, 20 };
const spreads: [2]f32 = .{ -0.3, 0.3 };
const patches = .{ .amount = amounts, .spread = spreads };

/// The noise `levels` (`Fbm.level`) that a prop grows between, for a biome's
/// `spread` of it: above 0 it grows on more ground, below 0 in fewer, smaller
/// patches. The noise is mostly within 0.2 of 0.5.
pub fn widened(levels: [2]f32, spread: f32) [2]f32 {
    return .{ levels[0] - spread, levels[1] - spread };
}

/// Amount and spread of the shrooms of one age.
pub const Patches = struct { amount: f32, spread: f32 };

pub fn shroom(t: *const Traits, age: Age) Patches {
    return switch (age) {
        inline else => |a| of: {
            const p = @field(t, "shroom_" ++ @tagName(a));
            break :of .{ .amount = p.amount, .spread = p.spread };
        },
    };
}

/// Every biome's.
pub const Table = std.enums.EnumArray(Biome, Traits);

/// Biomes that differ in colour alone.
pub const neutral: Table = .initFill(.{});

// ---- Tuning: change these to change a biome. ----

pub const biomes: Table = .init(.{
    .blue = .{
        .tree_pose = .{ .droop = .{ 1, 12 } },
        .tree_growth = .{ .air = 0.12 },
        .young_trees = .{ .amount = 3, .spread = 1 },
        .stones = .{ .amount = 0.3, .spread = -0.12 },
    },
    .purple = .{
        .tree_pose = .{ .lean = .{ 0, 20 }, .bend = .{ 35, 110 }, .bends = .{ 1.5, 5 } },
        .tree_growth = .{ .air = 0.5 },
        .stones = .{ .minerals = .{ .quartz = 15 } },
        .young_trees = .{ .amount = 0 },
    },
    .red = .{
        .tree_pose = .{ .droop = .{ -1, 4 } },
        .stones = .{ .amount = 2, .spread = 0.04, .minerals = .{ .malachite = 8 } },
        .shroom_infant = .{ .amount = 0 },
        .shroom_youth = .{ .amount = 0 },
        .shroom_adult = .{ .amount = 0 },
        .shroom_ancient = .{ .amount = 0 },
    },
    .yellow = .{
        .tree_growth = .{ .size = 0.33, .air = 0.33 },
        .stones = .{ .amount = 2, .size = 1.6, .minerals = .{ .sulphur = 12 } },
    },
    .cyan = .{
        .shroom_adult = .{ .amount = 3, .spread = 0.1 },
        .shroom_ancient = .{ .amount = 10, .spread = 0.15 },
        .stones = .{ .amount = 0.5, .spread = -0.05, .minerals = .{ .rhodonite = 12 } },
    },
});

/// What to look for in each: the `biomes` above in words.
pub const briefs: std.enums.EnumArray(Biome, [:0]const u8) = .init(.{
    .blue = "Trees that hang to the ground, thickets round them, hardly a stone",
    .purple = "Bent, leaning trees, white quartz, nothing growing under them",
    .red = "Rock fields of green malachite, and not a shroom",
    .yellow = "Trees a third of the size, fields of big yellow sulphur stones",
    .cyan = "Ancient and adult shrooms in crowds, a few rose rhodonite stones",
});

// ---------------------------------------------------------

/// The traits of any place in a world.
pub const Map = struct {
    biomes: Biomes = .{},
    table: Table = neutral,

    /// A world's: its biome map, and what each of them changes.
    pub fn of(seeds: world.Seeds, table: Table) Map {
        return .{ .biomes = .{ .seed = seeds.biome }, .table = table };
    }

    /// Those of `cell`.
    pub fn at(m: *const Map, cell: Hex) *const Traits {
        return m.table.getPtrConst(m.biomes.at(cell));
    }

    /// Those of part `index` of `cell`: of the biome that colours it.
    pub fn ofPart(m: *const Map, cell: Hex, index: u8) *const Traits {
        return m.table.getPtrConst(m.biomes.ofPart(cell, index));
    }
};

const testing = std.testing;

/// What a walker would call one trait: fields that show as one thing.
const Extreme = enum { trees, stone_cover, mineral, shrooms, young_trees };

/// The traits in which `t` isn't neutral.
fn extremes(t: Traits) std.enums.EnumSet(Extreme) {
    const none: Traits = .{};
    var set: std.enums.EnumSet(Extreme) = .empty;
    const eql = std.meta.eql;
    set.setPresent(.trees, t.tree_pose != null or !eql(t.tree_growth, none.tree_growth));
    set.setPresent(.stone_cover, t.stones.amount != 1 or t.stones.spread != 0 or t.stones.size != 1);
    set.setPresent(.mineral, !eql(t.stones.minerals, none.stones.minerals));
    for (std.enums.values(Age)) |age| {
        if (!eql(t.shroom(age), none.shroom(age))) set.insert(.shrooms);
    }
    set.setPresent(.young_trees, !eql(t.young_trees, none.young_trees));
    return set;
}

test "poses stay in their biome's ranges, bend both ways, and go back to the plain tree" {
    for (std.enums.values(Biome)) |b| {
        const t = biomes.get(b);
        const from = t.tree_pose orelse continue;
        var sides: [2]usize = @splat(0);
        for (0..50) |i| {
            var rng: Rng = .init(7, .{ @intCast(i), 3 }, 1);
            const again = rng;
            const p = from.draw(&rng, 0).?;
            try testing.expect(p.droop >= from.droop[0] and p.droop <= from.droop[1]);
            try testing.expect(p.lean >= from.lean[0] and p.lean <= from.lean[1]);
            try testing.expect(@abs(p.bend) >= from.bend[0] and @abs(p.bend) <= from.bend[1]);
            sides[@intFromBool(p.bend > 0)] += 1;
            rng = again;
            const half = from.draw(&rng, 0.5).?;
            for ([_]f32{ half.droop, half.lean, half.bend }, [_]f32{ (p.droop + 1) / 2, p.lean / 2, p.bend / 2 }) |got, want| try testing.expectApproxEqAbs(want, got, 1e-4);
            try testing.expectEqual(null, from.draw(&rng, 1));
        }
        if (from.bend[1] > 0) try testing.expect(sides[0] > 10 and sides[1] > 10);
    }
}

test "every biome has two to four extremes, and no rare mineral or tree is two biomes'" {
    var homes: std.enums.EnumArray(minerals.Kind, usize) = .initFill(0);
    for (std.enums.values(Biome), 0..) |b, i| {
        const t = biomes.get(b);
        const n = extremes(t).count();
        try testing.expect(n >= 2 and n <= 4);
        inline for (@typeInfo(@TypeOf(t.stones.minerals)).@"struct".field_names) |name| {
            homes.getPtr(@field(minerals.Kind, name)).* += @intFromBool(@field(t.stones.minerals, name) > 1);
        }
        for (std.enums.values(Biome)[i + 1 ..]) |o| {
            const other = biomes.get(o);
            if (extremes(t).contains(.trees)) try testing.expect(!std.meta.eql(t.tree_growth, other.tree_growth) or !std.meta.eql(t.tree_pose, other.tree_pose));
        }
    }
    for (std.enums.values(minerals.Kind)) |kind| try testing.expectEqual(@intFromBool(kind != .basalt), homes.get(kind));
}

test "blue hangs only, the most and the lowest, yellow stays within a third" {
    const red = biomes.get(.red).tree_pose.?.droop;
    const blue = biomes.get(.blue).tree_pose.?.droop;
    try testing.expect(blue[0] >= 1 and blue[1] > red[1]);
    for (std.enums.values(Biome)) |b| if (b != .blue) try testing.expect(biomes.get(.blue).tree_growth.air < biomes.get(b).tree_growth.air);
    try testing.expect(biomes.get(.yellow).tree_growth.size <= 0.33);
}
