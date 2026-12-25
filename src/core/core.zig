//! Engine-agnostic building blocks: no raylib, no flecs. Everything here runs
//! under `zig build test` with no window, GPU or ECS world.
pub const FixedClock = @import("FixedClock.zig");
pub const FrameStats = @import("FrameStats.zig");
pub const palette = @import("palette.zig");
pub const sprite = @import("sprite.zig");
pub const sky = @import("sky.zig");
pub const Vec3 = @import("vec.zig").Vec3;
pub const Aabb = @import("Aabb.zig");
pub const Frustum = @import("Frustum.zig");
pub const Hex = @import("Hex.zig");
pub const Chunk = @import("Chunk.zig");
pub const world = @import("world.zig");
pub const Terrain = @import("Terrain.zig");
pub const Edits = @import("Edits.zig");
pub const dig = @import("dig.zig");
pub const ChunkMesh = @import("ChunkMesh.zig");
pub const DigBurst = @import("DigBurst.zig");
pub const Fbm = @import("Fbm.zig");
pub const Biomes = @import("Biomes.zig");
pub const Rng = @import("Rng.zig");
pub const outline = @import("outline.zig");
pub const scatter = @import("scatter.zig");
pub const Part = @import("Part.zig");
pub const Stone = @import("Stone.zig");
pub const stones = @import("stones.zig");
pub const PropMesh = @import("PropMesh.zig");
pub const stone_mesh = @import("stone_mesh.zig");
pub const shroom_mesh = @import("shroom_mesh.zig");
pub const Species = @import("Species.zig");
pub const Shroom = @import("Shroom.zig");
pub const shrooms = @import("shrooms.zig");
pub const CellField = @import("CellField.zig");
pub const Tree = @import("Tree.zig");
pub const TreeShape = @import("TreeShape.zig");
pub const trees = @import("trees.zig");
pub const Forest = @import("Forest.zig");
pub const CellParts = @import("CellParts.zig");
pub const Plant = @import("Plant.zig");
pub const undergrowth = @import("undergrowth.zig");
pub const Sprouts = @import("Sprouts.zig");
pub const tree_mesh = @import("tree_mesh.zig");
pub const props = @import("props.zig");
pub const ground = @import("ground.zig");
pub const Hull = @import("Hull.zig");
pub const Sticker = @import("Sticker.zig");
pub const Blockers = @import("Blockers.zig");
pub const Brush = @import("Brush.zig");
pub const streaming = @import("streaming.zig");
pub const motion = @import("motion.zig");
pub const Drag = @import("Drag.zig");
pub const Aim = @import("Aim.zig");
pub const Menu = @import("Menu.zig");
pub const SeedEntry = @import("SeedEntry.zig");
pub const title = @import("title.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
