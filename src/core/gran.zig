//! The gran (Norway spruce) of the "Hex gran mesh" prototype, as triangles in tree space: the stem's foot at the origin,
//! up along +y, `height` tall. `tree_mesh` builds each kind of `Tree` from
//! it once and places a copy per tree.
//!
//! A tree is `n` levels on a hexagonal stem. Each level is 6 fronds 60° apart,
//! each level turned 30° on the one below. A frond is a solid of hexagonal
//! section (`frond`), level from the stem out to 0.35 of its length, then
//! drooping to its tip. Below the top share of the levels each frond reaches an
//! equilateral triangle with its apex at `height`; in the top share each level is
//! `kt` of the one under it.
//!
//! `level` makes one level as a single closed mesh: the union of its 6 fronds.
//! The fronds overlap round the stem, so each is clipped to its own 60° wedge
//! (the planes halfway to its neighbours) and the cut faces are left out: the
//! neighbour's cut lies on the same plane with the same outline, so the pieces
//! close each other. That drops the 6 root caps and every face hidden inside a
//! neighbour. It is exact where only two fronds overlap at a point, which is all
//! of a level but the stem's axis: there a frond's part that crosses into its
//! neighbour's wedge, and isn't also inside that neighbour, is lost (a sliver
//! next to the cut, none at the default presets' widths that shows).

const std = @import("std");

pub const V = @Vector(3, f32);

/// The tree's fixed shape, as in the prototype.
pub const height: f32 = 5.4; // the triangle's apex
pub const stem_radius: f32 = 0.2; // at the foot
pub const first_level: f32 = 1.0; // the bottom level's height
pub const last_level: f32 = height * 0.9; // the top level's height
pub const zigzag_deg: f32 = 30; // each level turned on the one below
const slope = @tan(std.math.degreesToRadians(30.0)); // half the triangle's 60° apex

pub const max_levels = 32;

pub const Params = struct {
    n: u32 = 12, // levels
    w: f32 = 0.7, // frond width, a share of its length
    t: f32 = 1, // frond thickness, a share of its width
    d: f32 = 0.18, // droop at the bottom level
    dt: f32 = 0.01, // droop at the centre level and above (negative bends up)
    kt: f32 = 0.75, // in the top share, each level is kt of the one under it
    ts: f32 = 0.2, // the top share of the levels

    pub fn check(p: Params) error{BadParams}!void {
        if (p.n < 2 or p.n > max_levels) return error.BadParams;
        if (!(p.w > 0) or !(p.t > 0) or !(p.kt > 0) or !(p.ts >= 0 and p.ts <= 1)) return error.BadParams;
    }
};

pub const Preset = struct { name: []const u8, p: Params };

/// The prototype's presets, the first being the default. `Tree.Kind` names
/// them in this order.
pub const presets = [_]Preset{
    .{ .name = "perfect-xmas", .p = .{} },
    .{ .name = "golden-xmas", .p = .{ .n = 9, .w = 0.4, .t = 0.75, .d = 0.15, .dt = 0, .kt = 0.6, .ts = 0.3 } },
    .{ .name = "furu", .p = .{ .n = 6, .w = 0.42, .t = 0.35, .d = 0.15, .dt = 0, .kt = 0.6, .ts = 0.3 } },
    .{ .name = "young-gran", .p = .{ .n = 4, .w = 0.45, .t = 0.7, .d = 0.08, .dt = -0.05, .kt = 0.6, .ts = 0.3 } },
    .{ .name = "slim-gran", .p = .{ .n = 8, .w = 0.3, .t = 0.7, .d = 0.12, .dt = -0.03, .kt = 0.6, .ts = 0.3 } },
    .{ .name = "old-heavy", .p = .{ .n = 10, .w = 0.38, .t = 0.6, .d = 0.2, .dt = 0.05, .kt = 0.6, .ts = 0.3 } },
};

pub fn preset(name: []const u8) ?Params {
    for (presets) |pr| if (std.mem.eql(u8, pr.name, name)) return pr.p;
    return null;
}

/// Each level's frond length, height and droop.
pub const Layout = struct {
    n: u32,
    n_top: u32,
    len: [max_levels]f32,
    y: [max_levels]f32,
    droop: [max_levels]f32,
};

pub fn layout(p: Params) Layout {
    const n = p.n;
    const n_top: u32 = @min(n - 1, @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(n)) * p.ts)))));
    const n_body = n - n_top;
    var out: Layout = .{ .n = n, .n_top = n_top, .len = undefined, .y = undefined, .droop = undefined };
    // a first guess, then sizes set heights and heights set sizes until they settle
    for (0..n_body) |i| out.len[i] = 1 - 0.5 * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n_body));
    topOn(&out, n_body, p.kt);
    for (0..8) |_| {
        heights(&out);
        for (0..n_body) |i| out.len[i] = (height - out.y[i]) * slope;
        topOn(&out, n_body, p.kt);
    }
    heights(&out);
    // heavy at the bottom, lighter going up: d at the bottom level to dt at the centre one
    const centre = @max(1, @as(f32, @floatFromInt(n - 1)) / 2);
    for (0..n) |i| {
        const f = @min(1, @as(f32, @floatFromInt(i)) / centre);
        out.droop[i] = p.d + (p.dt - p.d) * f;
    }
    return out;
}

fn topOn(l: *Layout, n_body: u32, kt: f32) void {
    var s = l.len[n_body - 1];
    for (n_body..l.n) |i| {
        s *= kt;
        l.len[i] = s;
    }
}

/// Gaps shrink with the fronds; the last level lands on `last_level`.
fn heights(l: *Layout) void {
    var sum: f32 = 0;
    for (0..l.n - 1) |i| sum += l.len[i];
    var y = first_level;
    for (0..l.n) |i| {
        l.y[i] = y;
        y += (last_level - first_level) * l.len[i] / sum;
    }
}

/// One frond along +x from the stem: rings of 6 corners (a ridge on top, a keel
/// under) at 0, 0.35 and 0.7 of its length, closed at the tip. 19 corners, 34 tris:
/// a cap at the stem (4), two bands (12 + 12), the tip (6).
pub const Frond = struct {
    v: [19]V,
    tris: [34][3]u8,

    /// The frond's flat faces, each a convex polygon of corner indices (counter-clockwise
    /// seen from outside): the cap at the stem (a hexagon), the 12 band quads (each band
    /// joins two rings that differ only by scale and height, so its quads are flat), the
    /// 6 tip triangles. A level clips faces, not triangles, so a clipped face stays one
    /// polygon and needs no more triangles than its corners.
    pub const Face = struct { len: u8, c: [6]u8 };
    pub const faces: [19]Face = blk: {
        var f: [19]Face = undefined;
        f[0] = .{ .len = 6, .c = .{ 0, 5, 4, 3, 2, 1 } };
        for (0..2) |ring| for (0..6) |k| {
            const a0 = ring * 6 + k;
            const a1 = ring * 6 + (k + 1) % 6;
            f[1 + ring * 6 + k] = .{ .len = 4, .c = .{ a0, a1, a1 + 6, a0 + 6, 0, 0 } };
        };
        for (0..6) |k| f[13 + k] = .{ .len = 3, .c = .{ 12 + k, 12 + (k + 1) % 6, 18, 0, 0, 0 } };
        break :blk f;
    };
};

pub fn frond(len: f32, w: f32, t: f32, droop: f32) Frond {
    const bend = 0.35;
    const rings = [3][2]f32{ .{ 0, 1 }, .{ 0.35, 1 }, .{ 0.7, 0.62 } }; // along, radius scale
    var fr: Frond = undefined;
    for (rings, 0..) |ring, ri| {
        const r = w * len * 0.5 * ring[1];
        for (0..6) |k| {
            const a = @as(f32, @floatFromInt(k)) * std.math.pi / 3.0;
            fr.v[ri * 6 + k] = .{ len * ring[0], dropAt(ring[0], bend, droop * len) + @cos(a) * r * t, @sin(a) * r };
        }
    }
    fr.v[18] = .{ len, dropAt(1, bend, droop * len), 0 };
    var i: usize = 0;
    for (1..5) |k| {
        fr.tris[i] = .{ 0, @intCast(k + 1), @intCast(k) };
        i += 1;
    }
    // each quad's diagonal mirrors its twin's across the frond's vertical plane, so a
    // level's neighbouring fronds cut along the same points (no T-junctions)
    for (0..2) |ring| for (0..6) |k| {
        const a0: u8 = @intCast(ring * 6 + k);
        const a1: u8 = @intCast(ring * 6 + (k + 1) % 6);
        if (k < 3) {
            fr.tris[i] = .{ a0, a1, a1 + 6 };
            fr.tris[i + 1] = .{ a0, a1 + 6, a0 + 6 };
        } else {
            fr.tris[i] = .{ a0, a1, a0 + 6 };
            fr.tris[i + 1] = .{ a1, a1 + 6, a0 + 6 };
        }
        i += 2;
    };
    for (0..6) |k| {
        fr.tris[i] = .{ @intCast(12 + k), @intCast(12 + (k + 1) % 6), 18 };
        i += 1;
    }
    return fr;
}

/// The inner part stays level out to `bend`; past it the frond bends down by `dy` at the tip.
fn dropAt(f: f32, bend: f32, dy: f32) f32 {
    if (f <= bend) return 0;
    const u = (f - bend) / (1 - bend);
    return -dy * u * u;
}

/// An indexed triangle mesh, its corners welded.
pub const Mesh = struct {
    v: std.ArrayList(V) = .empty,
    tris: std.ArrayList([3]u32) = .empty,
    weld: std.AutoHashMapUnmanaged([3]i32, u32) = .empty,

    pub fn deinit(m: *Mesh, gpa: std.mem.Allocator) void {
        m.v.deinit(gpa);
        m.tris.deinit(gpa);
        m.weld.deinit(gpa);
    }

    /// The corner at `p`, reusing one within 1e-4 of it.
    fn corner(m: *Mesh, gpa: std.mem.Allocator, p: V) !u32 {
        const q = 1e4;
        const key: [3]i32 = .{ @intFromFloat(@round(p[0] * q)), @intFromFloat(@round(p[1] * q)), @intFromFloat(@round(p[2] * q)) };
        const gop = try m.weld.getOrPut(gpa, key);
        if (!gop.found_existing) {
            gop.value_ptr.* = @intCast(m.v.items.len);
            try m.v.append(gpa, p);
        }
        return gop.value_ptr.*;
    }

    fn tri(m: *Mesh, gpa: std.mem.Allocator, a: V, b: V, c: V) !void {
        const ia = try m.corner(gpa, a);
        const ib = try m.corner(gpa, b);
        const ic = try m.corner(gpa, c);
        if (ia == ib or ib == ic or ia == ic) return; // welded to nothing
        try m.tris.append(gpa, .{ ia, ib, ic });
    }
};

/// Level `i` of the tree: its 6 fronds as one closed mesh, in tree space.
pub fn level(gpa: std.mem.Allocator, l: Layout, p: Params, i: usize, out: *Mesh) !void {
    const fr = frond(l.len[i], p.w, p.t, l.droop[i]);
    // the frond's wedge: within 30° of +x, the planes halfway to its neighbours
    const s30: f32 = 0.5;
    const c30: f32 = @sqrt(3.0) / 2.0;
    const planes = [2]V{ .{ s30, 0, c30 }, .{ s30, 0, -c30 } }; // keep dot >= 0
    for (0..6) |j| {
        const yaw = std.math.degreesToRadians(@as(f32, @floatFromInt(i)) * zigzag_deg + @as(f32, @floatFromInt(j)) * 60);
        for (Frond.faces) |face| {
            var poly: [max_poly]V = undefined;
            const n0: usize = face.len;
            var n = n0;
            for (face.c[0..n0], 0..) |c, k| poly[k] = fr.v[c];
            for (planes) |pl| n = clip(&poly, n, pl);
            if (n < 3) continue;
            for (1..n - 1) |k| try out.tri(gpa, place(poly[0], yaw, l.y[i]), place(poly[k], yaw, l.y[i]), place(poly[k + 1], yaw, l.y[i]));
        }
    }
}

/// A frond-space point turned by `yaw` round the stem (as three.js turns about y) and raised to `y`.
pub fn place(p: V, yaw: f32, y: f32) V {
    const c = @cos(yaw);
    const s = @sin(yaw);
    return .{ p[0] * c + p[2] * s, p[1] + y, -p[0] * s + p[2] * c };
}

const max_poly = 12; // a hexagon plus two crossings for each of two planes, and spare

/// Clip a convex polygon to the half-space `dot(n, p) >= 0` (Sutherland–Hodgman), in place.
/// A crossing is found from the edge's ends in a fixed order, so two triangles sharing
/// the edge get the same point.
fn clip(poly: *[max_poly]V, n: usize, plane: V) usize {
    const eps = 1e-6;
    var out: [max_poly]V = undefined;
    var m: usize = 0;
    for (0..n) |k| {
        const a = poly[k];
        const b = poly[(k + 1) % n];
        const da = @reduce(.Add, a * plane);
        const db = @reduce(.Add, b * plane);
        if (da >= -eps) {
            out[m] = a;
            m += 1;
        }
        if ((da >= -eps) != (db >= -eps)) {
            const lo_first = lessThan(a, b);
            const p0 = if (lo_first) a else b;
            const p1 = if (lo_first) b else a;
            const d0 = if (lo_first) da else db;
            const d1 = if (lo_first) db else da;
            const u = d0 / (d0 - d1);
            out[m] = p0 + (p1 - p0) * @as(V, @splat(u));
            m += 1;
        }
    }
    poly.* = out;
    return m;
}

fn lessThan(a: V, b: V) bool {
    inline for (0..3) |k| if (a[k] != b[k]) return a[k] < b[k];
    return false;
}

/// The stem: a hexagonal cone from `stem_radius` at the foot to a point at the top level.
pub fn stem(gpa: std.mem.Allocator, l: Layout, out: *Mesh) !void {
    const top: V = .{ 0, l.y[l.n - 1], 0 };
    for (0..6) |k| {
        try out.tri(gpa, stemCorner(k), stemCorner(k + 1), top);
    }
}

fn stemCorner(k: usize) V {
    const a = @as(f32, @floatFromInt(k)) * std.math.pi / 3.0;
    return .{ stem_radius * @sin(a), 0, stem_radius * @cos(a) };
}

// ---- tests ----

const testing = std.testing;

test "layout: levels climb to last_level and the body fills the triangle" {
    for (presets) |pr| {
        const l = layout(pr.p);
        try testing.expectApproxEqAbs(first_level, l.y[0], 1e-5);
        try testing.expectApproxEqAbs(last_level, l.y[l.n - 1], 1e-4);
        for (1..l.n) |i| try testing.expect(l.y[i] > l.y[i - 1] and l.len[i] < l.len[i - 1]);
        for (0..l.n - l.n_top) |i| try testing.expectApproxEqAbs((height - l.y[i]) * slope, l.len[i], 1e-3);
    }
}

test "layout: top share and droop" {
    const l = layout(.{});
    try testing.expectEqual(2, l.n_top); // 12 × 0.2, rounded
    try testing.expectApproxEqAbs(l.len[9] * 0.75, l.len[10], 1e-6);
    try testing.expectApproxEqAbs(0.18, l.droop[0], 1e-6);
    try testing.expectApproxEqAbs(0.01, l.droop[11], 1e-6);
}

/// Every edge of a closed, consistently wound mesh is used once each way.
fn expectClosed(m: Mesh) !void {
    var seen: std.AutoHashMapUnmanaged([2]u32, i32) = .empty;
    defer seen.deinit(testing.allocator);
    for (m.tris.items) |t| for (0..3) |k| {
        const a = t[k];
        const b = t[(k + 1) % 3];
        const key: [2]u32 = .{ @min(a, b), @max(a, b) };
        const gop = try seen.getOrPut(testing.allocator, key);
        if (!gop.found_existing) gop.value_ptr.* = 0;
        gop.value_ptr.* += if (a < b) 1 else -1;
    };
    var it = seen.valueIterator();
    while (it.next()) |v| try testing.expectEqual(0, v.*);
}

fn volume(m: Mesh) f32 {
    var vol: f32 = 0;
    for (m.tris.items) |t| {
        const a = m.v.items[t[0]];
        const b = m.v.items[t[1]];
        const c = m.v.items[t[2]];
        const cr: V = .{ b[1] * c[2] - b[2] * c[1], b[2] * c[0] - b[0] * c[2], b[0] * c[1] - b[1] * c[0] };
        vol += @reduce(.Add, a * cr) / 6;
    }
    return vol;
}

test "frond: closed, wound outward" {
    var m: Mesh = .{};
    defer m.deinit(testing.allocator);
    const fr = frond(1.5, 0.5, 0.8, 0.2);
    for (fr.tris) |t| try m.tri(testing.allocator, fr.v[t[0]], fr.v[t[1]], fr.v[t[2]]);
    try testing.expectEqual(34, m.tris.items.len);
    try expectClosed(m);
    try testing.expect(volume(m) > 0);
}

test "level: every preset's levels are closed, outward, and smaller than 6 fronds" {
    for (presets) |pr| {
        const l = layout(pr.p);
        for (0..l.n) |i| {
            var m: Mesh = .{};
            defer m.deinit(testing.allocator);
            try level(testing.allocator, l, pr.p, i, &m);
            expectClosed(m) catch |e| {
                std.debug.print("{s} level {d} is open\n", .{ pr.name, i });
                return e;
            };
            try testing.expect(volume(m) > 0);
            try testing.expect(m.tris.items.len < 6 * 34);
        }
    }
}

test "level: the union holds no more than the fronds and at least one of them" {
    const p: Params = .{};
    const l = layout(p);
    var m: Mesh = .{};
    defer m.deinit(testing.allocator);
    try level(testing.allocator, l, p, 0, &m);
    var one: Mesh = .{};
    defer one.deinit(testing.allocator);
    const fr = frond(l.len[0], p.w, p.t, l.droop[0]);
    for (fr.tris) |t| try one.tri(testing.allocator, fr.v[t[0]], fr.v[t[1]], fr.v[t[2]]);
    try testing.expect(volume(m) <= 6 * volume(one));
    try testing.expect(volume(m) >= volume(one));
}

test "stem: 6 tris up to the top level" {
    var m: Mesh = .{};
    defer m.deinit(testing.allocator);
    const l = layout(.{});
    try stem(testing.allocator, l, &m);
    try testing.expectEqual(6, m.tris.items.len);
}
