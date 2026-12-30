//! Every number placement goes by, but a world's seeds: one pool per kind of prop,
//! the same everywhere, and what each biome changes about them (`Traits`). The
//! defaults are the game's; `game.params` keeps live copies in the ECS and hands
//! over a new set, which `TerrainStream` takes only when it drops every chunk, so
//! all that stands was placed by one.
const ShroomPool = @import("ShroomPool.zig");
const Traits = @import("Traits.zig");
const StonePool = @import("stones.zig").Pool;
const TreePool = @import("trees.zig").Pool;
const YoungTreePool = @import("undergrowth.zig").Pool;
const Params = @This();

stones: StonePool = .{},
shrooms: ShroomPool.Ages = .of(.steinsopp),
young_trees: YoungTreePool = .{},
trees: TreePool = .{},
biomes: Traits.Table = Traits.biomes,

/// The world's numbers with no biome changing them.
pub const neutral: Params = .{ .biomes = Traits.neutral };
