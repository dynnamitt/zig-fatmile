//! Every mineral there is.
const std = @import("std");
const color = @import("geom").color;
const Mineral = @import("Mineral.zig");

pub const Kind = enum { basalt, quartz, malachite, rhodonite, sulphur };

pub fn of(kind: Kind) *const Mineral {
    return switch (kind) {
        .basalt => &basalt,
        .quartz => &quartz,
        .malachite => &malachite,
        .rhodonite => &rhodonite,
        .sulphur => &sulphur,
    };
}

// Walls, then the bevel ring, then the top, each a little lighter, so the top
// edge reads even out of the sun. All but basalt lean less to the ground, to
// stand out from it in every biome (tested in `core.stone_mesh`).

/// Dusky plum: the common stone.
const basalt: Mineral = .{
    .name = "basalt",
    .material = .{ .colors = .{ .side = 0x3E3036FF, .bevel = 0x56454AFF, .top = 0x6E5C5CFF }, .ground_blend = 0.55 },
};

/// Milky white.
const quartz: Mineral = .{
    .name = "quartz",
    .material = .{ .colors = .{ .side = 0xB0A8A8FF, .bevel = 0xD2CCC6FF, .top = 0xF6F4F0FF }, .ground_blend = 0.1 },
};

/// Deep green.
const malachite: Mineral = .{
    .name = "malachite",
    .material = .{ .colors = .{ .side = 0x1E5442FF, .bevel = 0x2C7254FF, .top = 0x3C9166FF }, .ground_blend = 0.25 },
};

/// Rose.
const rhodonite: Mineral = .{
    .name = "rhodonite",
    .material = .{ .colors = .{ .side = 0x74304EFF, .bevel = 0x9C4266FF, .top = 0xC4567EFF }, .ground_blend = 0.25 },
};

/// Dusty yellow.
const sulphur: Mineral = .{
    .name = "sulphur",
    .material = .{ .colors = .{ .side = 0x8E7C28FF, .bevel = 0xB6A232FF, .top = 0xDCC83CFF }, .ground_blend = 0.25 },
};

test "every mineral's top is lighter than its bevel, and that than its side" {
    for (std.enums.values(Kind)) |kind| {
        const m = of(kind).material.colors;
        try std.testing.expect(color.luma(m.side) < color.luma(m.bevel) and color.luma(m.bevel) < color.luma(m.top));
    }
}
