//! What the shape libraries and the game both build on: vectors, a seeded random
//! stream, irregular hexagons, colour maths. Imports nothing, and knows no
//! prop, terrain or player.
pub const Vec3 = @import("vec.zig").Vec3;
pub const Rng = @import("Rng.zig");
pub const outline = @import("outline.zig");
pub const color = @import("color.zig");
pub const Probe = @import("Probe.zig");

/// How finely a prop is drawn.
pub const Lod = enum { near, far };

test {
    @import("std").testing.refAllDecls(@This());
}
