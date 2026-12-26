//! One shroom's shape: a stem and a cap, both hexagonal, round an upright
//! axis, as offsets from its base's centre. The cap is a regular hexagon; the
//! stem's corners stray a little (more with age, `Species`). `mesh` builds its
//! triangles; where it stands is the game's to say.
//!
//! It is made in two steps, so the game can raise a cap in between:
//! `Measures.draw`, then `init`.
const std = @import("std");
const geom = @import("geom");
const Species = @import("Species.zig");
const Rng = geom.Rng;
const Vec3 = geom.Vec3;
const Form = @This();

species: Species.Kind,
age: Species.Age,
/// The stem's widest outline as offsets from the axis, level (`y` 0),
/// counter-clockwise round world up. Convex, six different side lengths.
stem: [6]Vec3,
/// Distance from the stem's axis to its farthest corner.
stem_reach: f32,
/// Distance from the axis to each corner of the cap's regular hexagon.
cap_reach: f32,
/// Angle of the cap's first corner round world up, from +x towards −z
/// (counter-clockwise from above).
cap_turn: f32,
/// The cap's underside above the base.
underside: f32,
/// The cap's top above the base.
top: f32,
/// Light on this shroom, as a fraction: shrooms differ a little.
shade: f32,
/// Its cap's colours scaled by this: some darker, some lighter
/// (`Species.capTone`).
tone: f32,

/// How a stem strays from a regular hexagon, but for the age's own jitter.
const stem_jitter: geom.outline.Jitter = .{ .angle = 0, .reach = 0, .min_side = 1e-3, .attempts = 32 };
/// The fraction of the top a cap is at least.
const min_cap_height: f32 = 0.15;

/// One shroom's measures, in metres: what decides whether it fits somewhere.
pub const Measures = struct {
    top: f32,
    cap: f32,
    stem: f32,
    under: f32,

    /// The measures of a shroom of `size` (`0..1` within its age's ranges).
    pub fn draw(kind: Species.Kind, age: Species.Age, size: f32, rng: *Rng) Measures {
        const sp = Species.of(kind);
        const look = sp.look(age);
        const top = near(look.top, size, sp.spread, rng);
        const cap = near(look.cap_reach, size, sp.spread, rng);
        const stem = cap / rng.range(look.cap_per_stem);
        const under = switch (look.underside) {
            .of_top => |f| top * rng.range(f),
            .metres => |m| near(m, size, sp.spread, rng),
        };
        return .{ .top = top, .cap = cap, .stem = stem, .under = @min(under, top * (1 - min_cap_height)) };
    }

    /// `range` read at `size`, straying by up to half of `spread`.
    fn near(range: [2]f32, size: f32, spread: f32, rng: *Rng) f32 {
        return std.math.lerp(range[0], range[1], std.math.clamp(size + (rng.unit() - 0.5) * spread, 0, 1));
    }

    /// The widest of its stem and cap.
    pub fn reach(m: Measures) f32 {
        return @max(m.cap, m.stem);
    }

    /// With its underside at `under`, the whole cap moved with it.
    pub fn raised(m: Measures, under: f32) Measures {
        var out = m;
        out.top += under - m.under;
        out.under = under;
        return out;
    }
};

/// A shroom that measures `m`. Null if its stem found no outline.
/// @param height {f32} how high the ground it stands on is, `0..1`: its cap's
///   tone leans by it.
pub fn init(kind: Species.Kind, age: Species.Age, m: Measures, height: f32, rng: *Rng) ?Form {
    const sp = Species.of(kind);
    var jitter = stem_jitter;
    jitter.angle, jitter.reach = sp.look(age).stem_jitter;
    const turn = rng.range(.{ 0, std.math.tau });
    const flat = geom.outline.jittered(rng, jitter, turn, .{}) orelse return null;
    // (u, v) counter-clockwise → world (x, z) with v along −z.
    var stem: [6]Vec3 = undefined;
    for (&stem, flat) |*w, p| w.* = .{ .x = p[0] * m.stem, .y = 0, .z = -p[1] * m.stem };
    return .{
        .species = kind,
        .age = age,
        .stem = stem,
        .stem_reach = m.stem,
        .cap_reach = m.cap,
        .cap_turn = rng.range(.{ 0, std.math.pi / 3.0 }),
        .underside = m.under,
        .top = m.top,
        .shade = rng.range(sp.shade),
        .tone = sp.capTone(height, rng.unit()),
    };
}

/// The cap's corners as offsets from the axis, level, counter-clockwise
/// round world up.
pub fn capCorners(f: Form) [6]Vec3 {
    var out: [6]Vec3 = undefined;
    for (&out, 0..) |*c, i| {
        const a = f.cap_turn + std.math.pi / 3.0 * @as(f32, @floatFromInt(i));
        c.* = .{ .x = f.cap_reach * @cos(a), .y = 0, .z = -f.cap_reach * @sin(a) };
    }
    return out;
}

/// The widest of its stem and cap: what it covers seen from above.
pub fn reach(f: Form) f32 {
    return @max(f.stem_reach, f.cap_reach);
}

/// A shroom whose stem is a regular hexagon of reach `stem`: for tests, here
/// and elsewhere, that need one of a given shape.
pub fn forTest(age: Species.Age, stem: f32, cap: f32, underside: f32, top: f32) Form {
    var f: Form = .{ .species = .steinsopp, .age = age, .stem = undefined, .stem_reach = stem, .cap_reach = stem, .cap_turn = 0, .underside = underside, .top = top, .shade = 1, .tone = 1 };
    f.stem = f.capCorners();
    f.cap_reach = cap;
    return f;
}

const testing = std.testing;

test "the cap: a regular hexagon, counter-clockwise from above" {
    var f: Form = .forTest(.adult, 0.3, 1.2, 1.1, 1.5);
    f.cap_turn = 0.4;
    const c = f.capCorners();
    for (c, 0..) |p, i| {
        const next = c[(i + 1) % 6];
        try testing.expectApproxEqAbs(1.2, p.length(), 1e-5);
        // A regular hexagon's side is its reach.
        try testing.expectApproxEqAbs(1.2, next.sub(p).length(), 1e-5);
        try testing.expect(p.cross(next).dot(Vec3.up) > 0);
    }
}

test "measures stay in their age's ranges, and a raised cap keeps its height" {
    for (std.enums.values(Species.Age)) |age| {
        const look = Species.of(.steinsopp).look(age);
        for (0..100) |i| {
            var rng: Rng = .init(5, .{ @intCast(i), 0 }, 0);
            const m: Measures = .draw(.steinsopp, age, rng.unit(), &rng);
            try testing.expect(m.top >= look.top[0] and m.top <= look.top[1]);
            try testing.expect(m.cap >= look.cap_reach[0] and m.cap <= look.cap_reach[1]);
            try testing.expect(m.under > 0 and m.under < m.top);
            const r = m.raised(m.under + 0.5);
            try testing.expectApproxEqAbs(m.top - m.under, r.top - r.under, 1e-5);
        }
    }
}

test "stems: convex, counter-clockwise from above, six different sides; older ones vary more" {
    const m: Measures = .{ .top = 1, .cap = 1, .stem = 0.5, .under = 0.6 };
    var spread: [4]f32 = @splat(0);
    for (std.enums.values(Species.Age), 0..) |age, k| {
        var made: usize = 0;
        for (0..300) |i| {
            var rng: Rng = .init(11, .{ @intCast(i), @intCast(k) }, 0);
            const o = (init(.steinsopp, age, m, 0, &rng) orelse continue).stem;
            made += 1;
            var far: f32 = 0;
            var sides: [6]f32 = undefined;
            for (o, 0..) |p, j| {
                const next = o[(j + 1) % 6];
                far = @max(far, p.length());
                try testing.expectEqual(0, p.y);
                try testing.expect(p.cross(next).dot(Vec3.up) > 0);
                sides[j] = next.sub(p).length();
            }
            try testing.expectApproxEqAbs(0.5, far, 1e-5);
            for (0..6) |x| for (x + 1..6) |y| try testing.expect(sides[x] != sides[y]);
            spread[k] += (std.mem.max(f32, &sides) - std.mem.min(f32, &sides)) / 0.5;
        }
        try testing.expect(made > 295);
    }
    for (0..3) |k| try testing.expect(spread[k + 1] > spread[k] * 1.3);
}
