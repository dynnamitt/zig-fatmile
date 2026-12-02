//! Fills a part of the terrain with small things, as stones (`stones`) and
//! infant shrooms (`shrooms`) are placed: one at a time until their bases
//! cover a target area, or until `attempts` tries in a row fail. With odds
//! `clump` a new one is tried just clear of one already in the part, else
//! anywhere in it: tight groups with open ground between them.
const std = @import("std");
const Part = @import("Part.zig");
const Rng = @import("Rng.zig");
const Vec3 = @import("vec.zig").Vec3;

/// The part being filled, and its plane.
pub const Plane = struct {
    part: *const Part,
    /// Its unit normal, pointing up.
    up: Vec3,
    /// `e1`, `e2` and `up` form a right-handed frame, so a rising angle in
    /// (e1, e2) turns counter-clockwise round `up`.
    e1: Vec3,
    e2: Vec3,
    /// Its edges' inward normals (`Part.inward`).
    edges: [6]Vec3,
};

/// Where to try a new one.
pub const Spot = union(enum) {
    /// Beside the placer's `index`th one in the part, in direction `dir`
    /// (a unit vector in the part's plane).
    beside: struct { index: usize, dir: Vec3 },
    /// At a point of the part.
    at: Vec3,
};

/// Fills `part` until `target` area is covered.
/// @param up {Vec3} the part's `normal`.
/// @param placer {anytype} a pointer to something with
///   `fn count() usize`: how many it placed in this part so far;
///   `fn draw(*Rng) D`: a new one's own draws, before its spot;
///   `fn place(*Rng, D, Spot, *const Plane) error{OutOfMemory}!?f32`: tries
///   it at the spot, appending it if it fits; the base area it covers, or
///   null if it doesn't fit.
pub fn fill(part: *const Part, up: Vec3, rng: *Rng, target: f32, attempts: u32, clump: f32, placer: anytype) error{OutOfMemory}!void {
    const fan = part.fan();
    const e1 = part.corners[1].sub(part.corners[0]).normalize();
    const plane: Plane = .{ .part = part, .up = up, .e1 = e1, .e2 = up.cross(e1), .edges = part.inward(up) };
    var covered: f32 = 0;
    var fails: u32 = 0;
    while (covered < target and fails < attempts) {
        const drawn = placer.draw(rng);
        const n = placer.count();
        const spot: Spot = if (n > 0 and rng.unit() < clump) beside: {
            const angle = rng.range(.{ 0, std.math.tau });
            const dir = plane.e1.scale(@cos(angle)).add(plane.e2.scale(@sin(angle)));
            break :beside .{ .beside = .{ .index = rng.index(n), .dir = dir } };
        } else .{ .at = part.uniformAt(fan, rng.unit(), rng.unit(), rng.unit()) };
        if (try placer.place(rng, drawn, spot, &plane)) |a| {
            fails = 0;
            covered += a;
        } else fails += 1;
    }
}
