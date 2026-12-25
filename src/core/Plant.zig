//! One young plant of the undergrowth: which species and seed it is grown from,
//! and where it stands, on any part of a cell. Placed by `undergrowth` before
//! it is grown (`Sprouts`), so its size is its height, not its trunk's.
const std = @import("std");
const Hex = @import("Hex.zig");
const Tree = @import("Tree.zig");
const TreeShape = @import("TreeShape.zig");
const Vec3 = @import("vec.zig").Vec3;
const undergrowth = @import("undergrowth.zig");
const Plant = @This();

species: TreeShape.Species,
/// The first seed to grow it from; `undergrowth.max_seeds` in a row are tried.
seed: u32,
/// The cell and the part of it (`Part.of`) it stands on.
cell: Hex,
part: u8,
/// Where its stem meets the ground.
at: Vec3,
/// The ground's slope there, as a tangent.
slope: f32,
/// How tall it stands over the ground, m.
height: f32,
/// Sixths of a circle it is turned by (`Tree.turn`).
turn: u8,
/// How much light it takes: each plant differs a little.
shade: f32,

/// About how far from its stem it may reach, m.
pub fn reach(p: Plant) f32 {
    return p.height * undergrowth.kindOf(p.species).reach;
}

/// The plant as a tree of `shape`, for `tree_mesh`: scaled to its height, its
/// foot as deep in the ground as the species has it, and on a slope deep
/// enough that no edge of it shows.
/// @param buried {f32} how much of the bare stem is under ground, `0..1`.
pub fn standing(p: Plant, shape: TreeShape, buried: f32) Tree {
    const under = buried * shape.trunk_height;
    const radius = p.height / (shape.height - under);
    return .{
        .cell = p.cell,
        .turn = p.turn,
        .base = .{ .x = p.at.x, .y = p.at.y - radius * (under + p.slope), .z = p.at.z },
        .radius = radius,
        .trunk_height = shape.trunk_height * radius,
        .shade = p.shade,
    };
}
