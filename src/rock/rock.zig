//! Rocks as shapes and materials: a mineral, a reach, a plane and a random
//! stream make a `Form`, and `mesh` its triangles, handed to whatever writer
//! the caller has. Knows no hex, chunk, biome or player: where rocks lie and
//! what a dig clears are the game's (`core.Stone`, `core.stones`).
pub const Form = @import("Form.zig");
pub const Material = @import("Material.zig");
pub const Mineral = @import("Mineral.zig");
pub const mesh = @import("mesh.zig");
pub const minerals = @import("minerals.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
