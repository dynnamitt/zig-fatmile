//! Every mineral there is.
const std = @import("std");
const color = @import("geom").color;
const Mineral = @import("Mineral.zig");

pub const Kind = enum { basalt };

pub fn of(kind: Kind) *const Mineral {
    return switch (kind) {
        .basalt => &basalt,
    };
}

/// Dusky plum. Walls, then the bevel ring, then the top, each a little
/// lighter, so the top edge reads even out of the sun.
const basalt: Mineral = .{
    .max_stretch = 1.6,
    .height = .{ 0.35, 0.7 },
    .inset = .{ 0.55, 0.75 },
    .shade = .{ 0.85, 1 },
    .material = .{ .side = 0x3E3036FF, .bevel = 0x56454AFF, .top = 0x6E5C5CFF, .ground_blend = 0.55 },
};

test "every mineral's top is lighter than its bevel, and that than its side" {
    for (std.enums.values(Kind)) |kind| {
        const m = of(kind).material;
        try std.testing.expect(color.luma(m.side) < color.luma(m.bevel) and color.luma(m.bevel) < color.luma(m.top));
    }
}
