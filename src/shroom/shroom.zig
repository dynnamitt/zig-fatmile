//! Shrooms as shapes: a species, an age, a size and a random stream make a
//! `Form`, and `mesh` its triangles, handed to whatever writer the caller has.
//! Knows no hex, chunk, biome or player: where shrooms grow and what they do is
//! the game's (`core.Shroom`, `core.shrooms`).
pub const Species = @import("Species.zig");
pub const Form = @import("Form.zig");
pub const mesh = @import("mesh.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
