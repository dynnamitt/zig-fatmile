//! The numbers placement goes by (`core.Params`), as entities to change while the
//! game runs, all under `tunables`:
//!
//! - `biomes`: `neutral`, whose traits change nothing, and the five biomes, each an
//!   `IsA` of it. A biome holds only the traits it sets itself (`core.Traits`), a
//!   component each, and inherits the rest, so the Explorer lists the two apart.
//! - `objects`: the world's own numbers, a pool per kind of prop.
//! - `species`: how flora grows each species, and where the young ones stand, and
//!   `world`: the terrain's settings. Read-only: nothing reads an edit of them.
//!
//! Nothing in the game reads these as it runs. `snapshot` copies them, kept to
//! their ranges, when the world is made anew or regrown (`TerrainStream`), so
//! everything loaded was placed by the same numbers. Edits aren't saved: copy good
//! ones back into `core`.
const std = @import("std");
const ecs = @import("zflecs");
const core = @import("core");
const flecs = @import("flecs.zig");
const tunable = @import("tunable.zig");

const Biome = core.Biomes.Biome;
const Params = core.Params;
const Traits = core.Traits;

/// The terrain's settings (`core.world`), to look at.
pub const World = struct {
    hex_size: f32 = core.world.hex_size,
    chunk_radius: u32 = core.world.chunk_radius,
    max_height: f32 = core.world.max_height,
    plain_height: f32 = core.world.plain_height,
    relief_scale: f32 = core.world.relief_scale,
    relief_octaves: u32 = core.world.relief_octaves,

    pub const brief = "The terrain's settings, in m. Read-only: an edit does nothing";
};

const root = "tunables";
const biomes_path = root ++ ".biomes";
const objects_path = root ++ ".objects";
const neutral_name = "neutral";

/// The pools: the entity's name under `objects`, and its value in a `Params`.
const pools = .{
    .{ "stones", .{"stones"} },
    .{ "shroom_infant", .{ "shrooms", "infant" } },
    .{ "shroom_youth", .{ "shrooms", "youth" } },
    .{ "shroom_adult", .{ "shrooms", "adult" } },
    .{ "shroom_ancient", .{ "shrooms", "ancient" } },
    .{ "young_trees", .{"young_trees"} },
    .{ "trees", .{"trees"} },
};

/// Registers the components and makes the entities, with `core`'s defaults.
pub fn register(world: *ecs.world_t) void {
    inline for (@typeInfo(Traits).@"struct".field_types) |F| {
        const T = Component(F);
        flecs.component(world, T);
        // Or an `IsA` would copy it to the biome, which then overrode it all.
        ecs.add_pair(world, ecs.id(T), ecs.OnInstantiate, ecs.Inherit);
    }
    inline for (pools) |pool| flecs.component(world, At(pool[1]));
    flecs.component(world, core.Habit);
    flecs.component(world, core.undergrowth.Kind);
    flecs.component(world, World);

    var defaults: Params = .{};
    const top = entity(world, 0, root, "What the world is grown by. After an edit press G in the game to regrow it; copy good values back into src/core");
    const biomes = entity(world, top, "biomes", "What each biome changes: its own traits, and those it inherits from neutral");
    const neutral = entity(world, biomes, neutral_name, "The world's own numbers, unchanged");
    setTraits(world, neutral, .{}, true);
    for (std.enums.values(Biome)) |b| {
        const e = entity(world, biomes, @tagName(b), Traits.briefs.get(b));
        ecs.add_pair(world, e, ecs.IsA, neutral);
        setTraits(world, e, defaults.biomes.get(b), false);
    }
    const objects = entity(world, top, "objects", "The world's own numbers, a pool per kind of prop, before a biome changes them");
    inline for (pools) |pool| {
        const T = At(pool[1]);
        flecs.set(world, entity(world, objects, pool[0], T.brief), T, at(&defaults, pool[1]).*);
    }
    const species = entity(world, top, "species", "How flora grows each species, and where the young ones stand. Read-only");
    for (std.enums.values(core.TreeShape.Species)) |s| {
        const e = entity(world, species, @tagName(s), null);
        if (@backingInt(s) >= core.TreeShape.Species.first_young) flecs.set(world, e, core.undergrowth.Kind, core.undergrowth.kindOf(s).*);
    }
    flecs.set(world, entity(world, top, "world", World.brief), World, .{});
}

/// Shows `habit`, number `index` of `species`.
pub fn showHabit(world: *ecs.world_t, species: core.TreeShape.Species, index: u32, habit: core.Habit) void {
    const parent = ecs.lookup_child(world, ecs.lookup(world, root ++ ".species"), @tagName(species));
    var buf: [32]u8 = undefined;
    const name = std.fmt.bufPrintSentinel(&buf, "habit_{d}", .{index + 1}, 0) catch unreachable;
    flecs.set(world, entity(world, parent, name, null), core.Habit, habit);
}

/// The numbers as they are now, within their ranges. Whatever someone deleted is
/// as `core` has it, or, for one trait of a biome, neutral.
pub fn snapshot(world: *const ecs.world_t) Params {
    var params: Params = .{};
    inline for (pools) |pool| {
        const T = At(pool[1]);
        const e = ecs.lookup(world, objects_path ++ "." ++ pool[0]);
        if (e != 0) if (ecs.get(world, e, T)) |now| {
            at(&params, pool[1]).* = tunable.within(T, now.*);
        };
    }
    inline for (comptime std.enums.values(Biome)) |b| {
        const e = ecs.lookup(world, biomes_path ++ "." ++ @tagName(b));
        if (e != 0) params.biomes.set(b, traitsOf(world, e));
    }
    return params;
}

/// `biome`'s traits as they are, its own and those it inherits.
fn traitsOf(world: *const ecs.world_t, biome: ecs.entity_t) Traits {
    var traits: Traits = .{};
    inline for (@typeInfo(Traits).@"struct".field_names, @typeInfo(Traits).@"struct".field_types) |name, F| {
        const T = Component(F);
        if (ecs.get(world, biome, T)) |now| @field(traits, name) = tunable.within(T, now.*);
    }
    return traits;
}

/// Gives `e` those of `traits` that aren't neutral, or, with `all`, every one but
/// the ones that may be missing.
fn setTraits(world: *ecs.world_t, e: ecs.entity_t, traits: Traits, all: bool) void {
    const none: Traits = .{};
    inline for (@typeInfo(Traits).@"struct".field_names, @typeInfo(Traits).@"struct".field_types) |name, F| {
        const value = @field(traits, name);
        const own: ?Component(F) = if (all or !std.meta.eql(value, @field(none, name))) value else null;
        if (own) |v| flecs.set(world, e, Component(F), v);
    }
}

/// The component of a trait: of one that may be missing, what it is when it isn't.
fn Component(comptime F: type) type {
    return switch (@typeInfo(F)) {
        .optional => |o| o.child,
        else => F,
    };
}

/// The field of `params` that `path`, one or two names, leads to.
fn at(params: *Params, comptime path: anytype) *At(path) {
    const first = &@field(params, path[0]);
    return if (path.len == 1) first else &@field(first, path[1]);
}

fn At(comptime path: anytype) type {
    const First = @FieldType(Params, path[0]);
    return if (path.len == 1) First else @FieldType(First, path[1]);
}

/// The entity `name` under `parent` (0: at the top), made if it isn't there.
/// @param brief {?[:0]const u8} says what it is in the Explorer.
fn entity(world: *ecs.world_t, parent: ecs.entity_t, name: [*:0]const u8, brief: ?[:0]const u8) ecs.entity_t {
    const e = ecs.entity_init(world, &.{ .parent = parent, .name = name });
    if (brief) |text| flecs.describe(world, e, text);
    return e;
}

const testing = std.testing;

fn lookup(world: *ecs.world_t, path: [*:0]const u8) !ecs.entity_t {
    const e = ecs.lookup(world, path);
    return if (e == 0) error.NoEntity else e;
}

test "untouched, a snapshot is the game's own numbers" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    try testing.expectEqualDeep(Params{}, snapshot(world));
}

test "a biome holds its own traits alone and inherits the rest" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    const red = try lookup(world, "tunables.biomes.red");
    try testing.expect(ecs.owns_id(world, red, ecs.id(Traits.Stones)));
    try testing.expect(ecs.owns_id(world, red, ecs.id(Traits.TreePose)));
    try testing.expect(!ecs.owns_id(world, red, ecs.id(Traits.YoungTrees)));
    try testing.expectEqual(Traits.YoungTrees{}, ecs.get(world, red, Traits.YoungTrees).?.*);
    try testing.expectEqual(null, ecs.get(world, try lookup(world, "tunables.biomes.cyan"), Traits.TreePose));
}

test "edits reach a snapshot, within their ranges; an edit of neutral, the biomes that inherit it" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    const young: Traits.YoungTrees = .{ .amount = 2 };
    flecs.set(world, try lookup(world, "tunables.biomes.neutral"), Traits.YoungTrees, young);
    flecs.set(world, try lookup(world, "tunables.biomes.cyan"), Traits.TreePose, .{ .droop = .{ 3, 99 } });
    flecs.set(world, try lookup(world, "tunables.objects.stones"), core.stones.Pool, .{ .max_cover = 7, .attempts = 0, .levels = .{ -1, 0.5 } });
    flecs.set(world, try lookup(world, "tunables.objects.shroom_adult"), core.ShroomPool, .{ .odds = 0.5, .max_slope = 8, .clearance = 1 });
    const p = snapshot(world);
    try testing.expectEqual(young, p.biomes.get(.red).young_trees);
    try testing.expectEqual(Traits.biomes.get(.blue).young_trees, p.biomes.get(.blue).young_trees); // its own
    try testing.expectEqual([2]f32{ 3, Traits.TreePose.ranges.droop[1] }, p.biomes.get(.cyan).tree_pose.?.droop);
    try testing.expectEqual(core.stones.Pool.ranges.max_cover[1], p.stones.max_cover);
    try testing.expectEqual(1, p.stones.attempts);
    try testing.expectEqual([2]f32{ 0, 0.5 }, p.stones.levels);
    try testing.expectEqual(0.5, p.shrooms.adult.odds);
    try testing.expectEqual((Params{}).shrooms.youth, p.shrooms.youth);
}

test "what is deleted goes back: a trait to neutral, a biome or pool to the game's own" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    ecs.remove(world, try lookup(world, "tunables.biomes.blue"), Traits.TreePose);
    ecs.remove(world, try lookup(world, "tunables.biomes.blue"), Traits.Stones);
    ecs.delete(world, try lookup(world, "tunables.biomes.red"));
    ecs.delete(world, try lookup(world, "tunables.objects.trees"));
    const p = snapshot(world);
    try testing.expectEqual(null, p.biomes.get(.blue).tree_pose);
    try testing.expectEqual(Traits.Stones{}, p.biomes.get(.blue).stones);
    try testing.expectEqualDeep(Traits.biomes.get(.red), p.biomes.get(.red));
    try testing.expectEqual((Params{}).trees, p.trees);
    ecs.delete(world, try lookup(world, "tunables"));
    try testing.expectEqualDeep(Params{}, snapshot(world));
}

test "the species are listed: the young ones with where they stand, all with their habits" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    register(world);
    var habit = std.mem.zeroes(core.Habit);
    habit.depth = 9;
    showHabit(world, .pine, 1, habit);
    try testing.expectEqual(9, ecs.get(world, try lookup(world, "tunables.species.pine.habit_2"), core.Habit).?.depth);
    try testing.expectEqual(core.undergrowth.kindOf(.herb).*, ecs.get(world, try lookup(world, "tunables.species.herb"), core.undergrowth.Kind).?.*);
}
