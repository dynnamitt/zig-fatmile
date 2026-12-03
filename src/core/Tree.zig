//! One tree: a gran (`gran`) of one `Kind`, standing upright on a part of
//! the terrain (a hex top, gap quad or junction, `Part`), its stem's foot
//! sunk into a sloped part far enough that no gap shows downhill. `trees`
//! places them; `tree_mesh` builds their triangles.
const std = @import("std");
const Hex = @import("Hex.zig");
const gran = @import("gran.zig");
const Vec3 = @import("vec.zig").Vec3;
const palette = @import("palette.zig");
const Tree = @This();

/// The gran's presets (`gran.presets`), in their order.
pub const Kind = enum {
    perfect_xmas,
    golden_xmas,
    furu,
    young_gran,
    slim_gran,
    old_heavy,

    /// Its shape's settings.
    pub fn params(k: Kind) gran.Params {
        return gran.presets[@backingInt(k)].p;
    }

    /// How tall it grows and how wide.
    pub fn look(k: Kind) Look {
        return looks.get(k);
    }
};

/// A kind's size: its height range and its girth.
pub const Look = struct {
    /// Height range, m: each tree draws one.
    height: [2]f32,
    /// Its fronds' reach (seen from above) as a fraction of the gran's
    /// equilateral triangle: below 1 a slimmer tree.
    girth: f32 = 1,
};

const looks: std.EnumArray(Kind, Look) = .init(.{
    .perfect_xmas = .{ .height = .{ 4.5, 7.5 } },
    .golden_xmas = .{ .height = .{ 4.5, 7.5 } },
    .furu = .{ .height = .{ 6, 9 } },
    .young_gran = .{ .height = .{ 2.2, 3.5 } },
    .slim_gran = .{ .height = .{ 5.5, 9 }, .girth = 0.7 },
    .old_heavy = .{ .height = .{ 6, 9.5 } },
});

comptime {
    for (std.enums.values(Kind), gran.presets) |k, p| {
        var name: [@tagName(k).len]u8 = @tagName(k).*;
        std.mem.replaceScalar(u8, &name, '_', '-');
        std.debug.assert(std.mem.eql(u8, &name, p.name));
    }
}

kind: Kind,
/// The cell owning the part it stands on.
cell: Hex,
/// That part's index in the cell (`Part.of`).
part: u8,
/// The stem's foot, on the part.
center: Vec3,
/// Height to the gran's apex, m: the top level's fronds stay under it.
height: f32,
/// Its kind's girth: frond reach over the gran's.
girth: f32,
/// Angle round world up, from +x towards −z (counter-clockwise from above).
turn: f32,
/// Distance from the stem's axis to the farthest frond tip.
reach: f32,
/// How far the stem's foot sinks below `center`.
sink: f32,
/// Light on this tree, as a fraction: trees differ a little.
shade: f32,
/// Its needles' colours scaled by this.
tone: f32,
/// Its needles' colour, before `tone` (`trees.needlesAt`).
needles: u32 = palette.needles,

/// Tree space (`gran`) to metres, up the stem.
pub fn scale(t: Tree) f32 {
    return t.height / gran.height;
}

/// The stem's radius at the foot, m.
pub fn stemRadius(t: Tree) f32 {
    return gran.stem_radius * t.scale() * t.girth;
}

/// World height of its apex, over every frond.
pub fn topY(t: Tree) f32 {
    return t.center.y + t.height;
}

/// Tree-space point `p` (`gran`) in the world.
pub fn place(t: Tree, p: Vec3) Vec3 {
    return t.placer().place(p);
}

/// `place`'s transform, worked out once for many points.
pub fn placer(t: Tree) Placer {
    const s = t.scale();
    return .{ .center = t.center, .up = s, .out = s * t.girth, .cos = @cos(t.turn), .sin = @sin(t.turn) };
}

/// Tree space to the world: scaled up by `up`, out by `out`, turned, at `center`.
pub const Placer = struct {
    center: Vec3,
    up: f32,
    out: f32,
    cos: f32,
    sin: f32,

    pub fn place(m: Placer, p: Vec3) Vec3 {
        const x = p.x * m.out;
        const z = p.z * m.out;
        return .{ .x = m.center.x + x * m.cos + z * m.sin, .y = m.center.y + p.y * m.up, .z = m.center.z - x * m.sin + z * m.cos };
    }
};

/// The bottom level's frond length of kind `k` in tree space, its reach.
pub fn baseReach(k: Kind) f32 {
    return gran.layout(k.params()).len[0];
}

/// A tree of kind `k` on level ground at `x`, `z`, for tests elsewhere.
pub fn forTest(k: Kind, x: f32, z: f32, height: f32) Tree {
    var t: Tree = .{ .kind = k, .cell = .zero, .part = 0, .center = .{ .x = x, .y = 0, .z = z }, .height = height, .girth = k.look().girth, .turn = 0, .reach = 0, .sink = 0, .shade = 1, .tone = 1 };
    t.reach = baseReach(k) * t.scale() * t.girth;
    return t;
}

const testing = std.testing;

test "place: scales, slims and turns round the foot" {
    var t: Tree = .forTest(.slim_gran, 3, -2, gran.height * 2);
    try testing.expectEqual(t.center, t.place(.zero));
    const up = t.place(.{ .x = 0, .y = 1, .z = 0 });
    try testing.expectApproxEqAbs(2, up.y, 1e-6);
    const out = t.place(.{ .x = 1, .y = 0, .z = 0 });
    try testing.expectApproxEqAbs(2 * t.girth, out.sub(t.center).length(), 1e-5);
    t.turn = std.math.pi / 2.0;
    // +x turned a quarter counter-clockwise from above: towards −z.
    const turned = t.place(.{ .x = 1, .y = 0, .z = 0 }).sub(t.center);
    try testing.expectApproxEqAbs(-2 * t.girth, turned.z, 1e-5);
    try testing.expectApproxEqAbs(0, turned.x, 1e-5);
}

test "reach: the bottom level's fronds, slimmer for the slim gran" {
    const wide: Tree = .forTest(.perfect_xmas, 0, 0, gran.height);
    const slim: Tree = .forTest(.slim_gran, 0, 0, gran.height);
    try testing.expectApproxEqAbs(gran.layout(.{}).len[0], wide.reach, 1e-6);
    try testing.expect(slim.reach < 0.75 * wide.reach);
}
