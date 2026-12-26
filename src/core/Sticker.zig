//! A flat border round a prop's silhouette, like a sticker's: what shows of
//! a black cutout behind the prop. The prop's convex pieces (a stone; a
//! shroom's stem and its cap) are each projected into the view, wrapped in a
//! convex outline, and that is pushed out by one width all the way round.
//! `render/outline.zig` fills the outlines and draws the prop over them.
const std = @import("std");
const shroom = @import("shroom");
const ChunkMesh = @import("ChunkMesh.zig");
const PropMesh = @import("PropMesh.zig");
const Shroom = @import("Shroom.zig");
const Stone = @import("Stone.zig");
const Vec3 = @import("geom").Vec3;
const props = @import("props.zig");
const shroom_mesh = @import("shroom_mesh.zig");
const Sticker = @This();

/// Most tris a piece may have: a shroom's stem or cap up close.
const max_tris = 48;
/// A tri cut by the near plane gives its corners in front and 2 cuts, 4 at most.
const max_points = max_tris * 4;
/// Where the border turns, it turns at most this much a corner, so it looks round.
const max_turn: f32 = std.math.pi / 6.0;
/// How far towards the eye the border lies from the silhouette, in widths,
/// so the ground just in front of the prop's foot doesn't hide it there. More
/// shows the rim at a lower angle, but also more of a foot sunk in a slope.
const forward_widths: f32 = 6;

/// Most corners a border has: one for each of the outline's, and one more
/// for every `max_turn` of the full turn.
pub const max_corners = max_points + 12;

/// Where the prop is seen from.
pub const View = struct {
    eye: Vec3,
    /// Unit length, at right angles to each other.
    right: Vec3,
    up: Vec3,
    forward: Vec3,
    /// Nothing nearer than this, along `forward`, is drawn.
    near: f32,

    /// The view along unit `dir`, not straight up or down.
    pub fn along(eye: Vec3, dir: Vec3, near: f32) View {
        const right = dir.cross(Vec3.up).normalize();
        return .{ .eye = eye, .right = right, .up = right.cross(dir), .forward = dir, .near = near };
    }

    /// `p` from the eye: right, up and forward.
    fn from(v: View, p: Vec3) Vec3 {
        const d = p.sub(v.eye);
        return .{ .x = d.dot(v.right), .y = d.dot(v.up), .z = d.dot(v.forward) };
    }
};

/// A point as seen: across and up the view, per metre of distance, and that
/// distance along the view.
const Seen = struct { x: f32, y: f32, depth: f32 };

/// The prop's near mesh (`props.nearMesh`), whose silhouette it borders.
mesh: PropMesh,
/// Its tris before this one are a piece, and the rest another, if any.
split: usize,

/// The sticker of `prop`, a `Stone` or a `Shroom`.
/// @param style {ChunkMesh.Style} how its mesh is lit.
/// @returns {Sticker} free with `deinit`.
pub fn of(gpa: std.mem.Allocator, prop: anytype, style: ChunkMesh.Style) error{OutOfMemory}!Sticker {
    const mesh = try props.nearMesh(gpa, prop, style);
    return .{ .mesh = mesh, .split = switch (@TypeOf(prop)) {
        Stone => mesh.vertexCount() / 3,
        Shroom => shroom.mesh.stemTris(shroom_mesh.Which.closeUp(prop).lod()),
        else => @compileError("not a prop"),
    } };
}

pub fn deinit(s: Sticker, gpa: std.mem.Allocator) void {
    s.mesh.deinit(gpa);
}

/// The border of piece `i` (0 or 1), filled: a convex polygon that holds
/// the piece's silhouette and `width` more on every side.
/// @param v {View} where it is seen from.
/// @param width {f32} the border's width, as a fraction of the distance.
/// @param buf {*[max_corners]Vec3} holds the result.
/// @returns {[]const Vec3} its corners in the world, counter-clockwise as
///   seen; empty if there is no such piece or it's behind the eye.
pub fn border(s: Sticker, i: u1, v: View, width: f32, buf: *[max_corners]Vec3) []const Vec3 {
    const all = s.mesh.vertexCount() / 3;
    const from: usize, const to: usize = if (i == 0) .{ 0, s.split } else .{ s.split, all };
    std.debug.assert(to - from <= max_tris);
    var points: [max_points]Seen = undefined;
    var n: usize = 0;
    for (from..to) |t| {
        const tri = s.mesh.triangle(t);
        for (tri, 0..) |p, k| {
            const a = v.from(p);
            const b = v.from(tri[(k + 1) % 3]);
            if (a.z >= v.near) {
                points[n] = seen(a);
                n += 1;
            }
            if ((a.z >= v.near) != (b.z >= v.near)) {
                points[n] = seen(a.lerp(b, (v.near - a.z) / (b.z - a.z)));
                n += 1;
            }
        }
    }
    var hull_buf: [max_points + 1]Seen = undefined;
    return grow(convexHull(points[0..n], &hull_buf), v, width, buf);
}

fn seen(p: Vec3) Seen {
    return .{ .x = p.x / p.z, .y = p.y / p.z, .depth = p.z };
}

/// The corners of the smallest convex polygon round `points`,
/// counter-clockwise (Andrew's monotone chain); empty if they have no area.
/// Sorts `points`.
fn convexHull(points: []Seen, buf: *[max_points + 1]Seen) []const Seen {
    if (points.len < 3) return &.{};
    std.mem.sortUnstable(Seen, points, {}, struct {
        fn before(_: void, a: Seen, b: Seen) bool {
            return if (a.x == b.x) a.y < b.y else a.x < b.x;
        }
    }.before);
    var n: usize = 0;
    // The lower side left to right, then the upper side back.
    for (points) |p| n = push(buf, n, 0, p);
    const lower = n - 1;
    for (1..points.len) |k| n = push(buf, n, lower, points[points.len - 1 - k]);
    // The last is the first again.
    return if (n > 3) buf[0 .. n - 1] else &.{};
}

/// Adds `p` to the chain that starts at `start`, dropping the corners that
/// it leaves not turning left.
fn push(buf: *[max_points + 1]Seen, len: usize, start: usize, p: Seen) usize {
    var n = len;
    while (n >= start + 2) : (n -= 1) {
        const a = buf[n - 2];
        const b = buf[n - 1];
        if ((b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) > 0) break;
    }
    buf[n] = p;
    return n + 1;
}

/// `hull` with every side moved out by `width`, its corners turned in steps
/// of `max_turn` at most, as world points.
fn grow(hull: []const Seen, v: View, width: f32, buf: *[max_corners]Vec3) []const Vec3 {
    var n: usize = 0;
    for (hull, 0..) |p, i| {
        const before = hull[(i + hull.len - 1) % hull.len];
        const after = hull[(i + 1) % hull.len];
        const in = outwards(before, p);
        const turn = @mod(outwards(p, after) - in, std.math.tau);
        const steps = @max(1, @ceil(turn / max_turn));
        // On the lines the sides moved to, so the border is never narrower.
        const r = width / @cos(turn / steps / 2);
        const depth = @max(p.depth * (1 - forward_widths * width), v.near);
        for (0..@intFromFloat(steps)) |k| {
            const a = in + turn * (@as(f32, @floatFromInt(k)) + 0.5) / steps;
            const across = v.right.scale(p.x + r * @cos(a)).add(v.up.scale(p.y + r * @sin(a)));
            buf[n] = v.eye.add(across.add(v.forward).scale(depth));
            n += 1;
        }
    }
    return buf[0..n];
}

/// The angle of the normal pointing out of the side from `a` to `b` of a
/// counter-clockwise polygon.
fn outwards(a: Seen, b: Seen) f32 {
    return std.math.atan2(a.x - b.x, b.y - a.y);
}

const testing = std.testing;

const test_width = 0.01;

/// Checks that `border` is convex and counter-clockwise as seen, and that
/// `p` lies inside it, `test_width` or more from every side.
/// @returns {f32} how far the nearest side is from `p`.
fn expectInside(corners: []const Vec3, v: View, p: Vec3) !f32 {
    const q = seen(v.from(p));
    var nearest = std.math.inf(f32);
    for (corners, 0..) |c, i| {
        const a = seen(v.from(c));
        const b = seen(v.from(corners[(i + 1) % corners.len]));
        const d = ((b.x - a.x) * (q.y - a.y) - (b.y - a.y) * (q.x - a.x)) / std.math.hypot(b.x - a.x, b.y - a.y);
        try testing.expect(d > test_width * 0.99);
        nearest = @min(nearest, d);
    }
    return nearest;
}

/// Every vertex of each piece lies the border's width or more inside it, and
/// each piece's border is no wider than that at the nearest.
fn expectBorders(prop: anytype, v: View) !void {
    const s: Sticker = try .of(testing.allocator, prop, .{});
    defer s.deinit(testing.allocator);
    const mesh = s.mesh;
    var buf: [max_corners]Vec3 = undefined;
    for ([_]u1{ 0, 1 }, [_]usize{ 0, s.split }, [_]usize{ s.split, mesh.vertexCount() / 3 }) |i, from, to| {
        const corners = s.border(i, v, test_width, &buf);
        if (from == to) {
            try testing.expectEqual(0, corners.len);
            continue;
        }
        try testing.expect(corners.len >= 12);
        var nearest = std.math.inf(f32);
        for (from..to) |t| for (mesh.triangle(t)) |p| {
            nearest = @min(nearest, try expectInside(corners, v, p));
        };
        try testing.expectApproxEqAbs(test_width, nearest, test_width * 0.02);
    }
}

test "the border holds the silhouette and its width all round: a stone, a shroom, an infant" {
    const dir = (Vec3{ .x = 0.2, .y = -0.5, .z = -1 }).normalize();
    const v: View = .along(.{ .x = 0, .y = 1.7, .z = 3 }, dir, 0.1);
    try expectBorders(Stone.forTest(.zero, 0.5, 0.3), v);
    try expectBorders(Shroom.forTest(.adult, 0.5, -1, 0.4, 1.2, 1.2, 1.6), v);
    try expectBorders(Shroom.forTest(.infant, 0, 0, 0.05, 0.1, 0.1, 0.2), v);
}

test "under a cap that reaches behind the eye the border stays in front; wholly behind there is none" {
    const s = Shroom.forTest(.ancient, 0, 0, 1, 4, 3, 4.5);
    const sticker: Sticker = try .of(testing.allocator, s, .{});
    defer sticker.deinit(testing.allocator);
    var buf: [max_corners]Vec3 = undefined;
    const eye: Vec3 = .{ .x = 0, .y = 1.7, .z = 3 };
    const v: View = .along(eye, .{ .x = 0, .y = 0, .z = -1 }, 0.1);
    for ([_]u1{ 0, 1 }) |i| {
        const corners = sticker.border(i, v, test_width, &buf);
        try testing.expect(corners.len > 3);
        for (corners) |c| {
            try testing.expect(std.math.isFinite(c.x + c.y + c.z));
            try testing.expect(v.from(c).z >= v.near * 0.999);
        }
    }
    // The stem, from outside the cap, looking away.
    const away: View = .along(.{ .x = 0, .y = 1.7, .z = 9 }, .{ .x = 0, .y = 0, .z = 1 }, 0.1);
    for ([_]u1{ 0, 1 }) |i| try testing.expectEqual(0, sticker.border(i, away, test_width, &buf).len);
}
