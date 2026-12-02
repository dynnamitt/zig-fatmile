//! Where shrooms grow: in patches over a chunk's terrain, after its stones.
//!
//! The game's own noise (`Settings.noise`, an `Fbm` like the stones', with
//! its own seed) gives a `level` in `0..1` everywhere: 0 outside a patch,
//! rising to 1 inside. Every age grows only in patches, so the big shrooms
//! stand among the infants.
//!
//! **Youth, adults and ancients** (`big`): each cell rolls once per age, at
//! `Species.Shape.odds` × the level at its centre, and takes the oldest age
//! it rolled that fits, at most one per cell. A shroom stands on one of its
//! cell's parts (`Part`: the hex top, a gap quad or a junction) no steeper
//! than its age's `max_slope`, its stem at least `stem_margin` inside the
//! part's edges seen from above. Every cell whose hexagon its cap reaches
//! must be an own cell of the chunk, and the cap's underside must clear the
//! highest of their heights by the age's `clearance` (a gap between two
//! cells never rises above the higher, so this bounds the ground under the
//! cap). A cap too low is raised, up to its age's `raise_to`, if that's
//! enough: an ancient on a hillside stands taller.
//! Two big shrooms keep their caps `cap_margin` apart, unless the younger
//! one stands wholly under the older's cap; the older wins, then the one
//! met first.
//!
//! **Infants** are placed part by part like stones (`stones.forPart`): the
//! level at a part's centroid sets how much of it they cover, up to
//! `max_cover`, in tight troops (`clump`). They keep clear of the part's
//! stones and of every big shroom: its stem, and its cap unless they fit
//! under it. Stones under a big shroom's stem or cap go.
//!
//! **Digs only take shrooms away.** Big shrooms are placed on the ground as
//! generated: every part a dug cell touches is put back at the cell's
//! `Edits.original` height first. So a dig never moves or adds one, and
//! infants and stones are checked against the same set. Then, as for
//! stones, a shroom whose part touches a dug cell is dropped, and `clearedBy`
//! names the ones a new dig clears. Every draw is seeded by `Settings.seed`
//! and a cell (and part), so a chunk built again gives the same shrooms.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const Fbm = @import("Fbm.zig");
const Hex = @import("Hex.zig");
const Part = @import("Part.zig");
const Shroom = @import("Shroom.zig");
const Species = @import("Species.zig");
const Stone = @import("Stone.zig");
const Terrain = @import("Terrain.zig");
const Vec3 = @import("vec.zig").Vec3;
const stones = @import("stones.zig");
const world = @import("world.zig");
const Rng = stones.Rng;
const Age = Species.Age;

pub const Settings = struct {
    /// Seeds every random draw.
    seed: u32 = world.shroom_seed,
    /// Where the patches are.
    noise: Fbm = .{ .seed = world.shroom_seed, .scale = 24 },
    /// Hex size of the terrain (centre to corner).
    hex_size: f32 = world.hex_size,
    /// Rings of cells per chunk, to tell own cells from others.
    chunk_radius: u32 = world.chunk_radius,
    species: Species.Kind = .steinsopp,
    /// Noise levels, mapped to `0..1`: no shrooms below the first, `level`
    /// 1 from the second. Above the stones', so patches are rarer.
    levels: [2]f32 = .{ 0.55, 0.72 },
    /// Most of a part's area its infants' caps cover: a quarter of the stones'.
    max_cover: f32 = 0.015,
    /// How far an infant's size leans small: the size draw is `u^small_bias`.
    small_bias: f32 = 1.5,
    /// A shroom that doesn't fit is tried once more at this fraction of its size.
    size_step: f32 = 0.6,
    /// Most clear ground an infant keeps round it, in metres; each draws its own.
    max_margin: f32 = 0.08,
    /// Odds that a new infant is drawn just clear of one already in its part.
    clump: f32 = 0.8,
    /// Failed tries in a row before a part takes no more infants.
    attempts: u32 = 12,
    /// Spots tried for a big shroom of one age in a cell.
    tries: u32 = 8,
    /// Ground kept between a stem and its part's edges, or anything else.
    stem_margin: f32 = 0.1,
    /// Ground kept between two caps, and below a cap over something else.
    cap_margin: f32 = 0.15,
};

/// A stem's farthest corner is normalized to this.
const min_side_difference: f32 = 1e-3;
/// Tries at a stem outline before a shroom is dropped.
const outline_attempts = 32;
/// Slack on a clumped infant's distance, as for stones.
const clump_slack: f32 = 1e-3;
/// The fraction of the top a cap is at least.
const min_cap_height: f32 = 0.15;
/// A regular hexagon's area over its reach squared.
const hexagon_area: f32 = 1.5 * std.math.sqrt(3.0);
/// The ages that `big` places, oldest first: the order cells roll and
/// conflicts resolve in.
pub const big_ages = [_]Age{ .ancient, .adult, .youth };

/// The patch level at world point `x`, `z`.
/// @returns {f32} in `0..1`.
pub fn level(s: Settings, x: f32, z: f32) f32 {
    const v = (s.noise.sample(x, z) + 1) / 2;
    return std.math.clamp((v - s.levels[0]) / (s.levels[1] - s.levels[0]), 0, 1);
}

/// Which big ages `cell` rolled, in `big_ages` order: the first draws of
/// its stream, so they hold whatever its ground is.
pub fn rolls(s: Settings, cell: Hex) [big_ages.len]bool {
    const at = cell.toWorld(s.hex_size);
    const lv = level(s, at[0], at[1]);
    var rng = bigRng(s, cell);
    var out: [big_ages.len]bool = undefined;
    for (&out, big_ages) |*o, age| o.* = rng.unit() < Species.of(s.species).shape(age).odds * lv;
    return out;
}

fn bigRng(s: Settings, cell: Hex) Rng {
    // Parts are 0..per_cell; this stream is the cell's own.
    return .init(s.seed, cell, Part.per_cell);
}

/// Appends chunk `chunk`'s shrooms to `out`, and removes from `stone_list`
/// the stones under a big one.
/// @param edits {anytype} has `fn edited(Hex) bool` and
///   `fn original(Hex) ?f32` (`Edits`): parts touching an edited cell grow
///   none, and big shrooms are placed on the ground as generated.
/// @param stone_list {*std.ArrayListUnmanaged(Stone)} the chunk's stones
///   (`stones.forChunk` with the same edits).
pub fn forChunk(s: Settings, chunk: Chunk, edits: anytype, stone_list: *std.ArrayListUnmanaged(Stone), gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Shroom)) error{OutOfMemory}!void {
    var bigs: std.ArrayListUnmanaged(Shroom) = .empty;
    defer bigs.deinit(gpa);
    try big(s, chunk, edits, gpa, &bigs);

    var kept: usize = 0;
    for (stone_list.items) |st| {
        if (blocked(s, bigs.items, st.center, st.reach, st.center.add(st.up.scale(st.height)).y)) continue;
        stone_list.items[kept] = st;
        kept += 1;
    }
    stone_list.shrinkRetainingCapacity(kept);

    for (bigs.items) |b| {
        if (!touches(s, chunk, b.cell, b.part, edits)) try out.append(gpa, b);
    }

    var cell_stones: std.ArrayListUnmanaged(Stone) = .empty;
    defer cell_stones.deinit(gpa);
    var part_stones: std.ArrayListUnmanaged(Stone) = .empty;
    defer part_stones.deinit(gpa);
    for (chunk.cells, 0..) |c, i| {
        const cell = c.hex();
        cell_stones.clearRetainingCapacity();
        for (stone_list.items) |st| if (st.cell.eql(cell)) try cell_stones.append(gpa, st);
        const tris = chunk.cellTris(i);
        for (0..Part.per_cell) |k| {
            const part: Part = .of(tris, @intCast(k));
            if (stones.touchesEdit(.{ .hex_size = s.hex_size }, part, edits)) continue;
            part_stones.clearRetainingCapacity();
            for (cell_stones.items) |st| if (st.part == k) try part_stones.append(gpa, st);
            try infants(s, part, cell, @intCast(k), part_stones.items, bigs.items, gpa, out);
        }
    }
}

/// Whether a dig of `cell` clears `shroom`: whether its part touches
/// `cell`, the stones' rule (`stones.partTouches`).
/// @param terrain {*const Terrain} holds the shroom's cell; a shroom of a
///   cell that isn't loaded is kept.
pub fn clearedBy(s: Settings, terrain: *const Terrain, cell: Hex, shroom: Shroom) bool {
    return stones.partTouches(s.hex_size, terrain, shroom.cell, shroom.part, cell);
}

/// Whether part `index` of own cell `cell` touches an edited cell.
fn touches(s: Settings, chunk: Chunk, cell: Hex, index: u8, edits: anytype) bool {
    const i = cellIndex(chunk, cell).?;
    return stones.touchesEdit(.{ .hex_size = s.hex_size }, Part.of(chunk.cellTris(i), index), edits);
}

/// Appends chunk `chunk`'s youth, adults and ancients to `out`, placed on
/// the ground as generated, including those on parts touching an edited
/// cell (`forChunk` drops them).
pub fn big(s: Settings, chunk: Chunk, edits: anytype, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Shroom)) error{OutOfMemory}!void {
    var found: std.ArrayListUnmanaged(Shroom) = .empty;
    defer found.deinit(gpa);
    for (chunk.cells, 0..) |_, i| {
        if (bigFor(s, chunk, i, edits)) |b| try found.append(gpa, b);
    }
    // Oldest first, then in cell order; each keeps clear of those before it.
    const first = out.items.len;
    for (big_ages) |age| for (found.items) |b| {
        if (b.age != age) continue;
        for (out.items[first..]) |o| {
            if (conflict(s, o, b)) break;
        } else try out.append(gpa, b);
    };
}

/// Whether `b` may not stand where it is beside `a`, which is as old or older.
fn conflict(s: Settings, a: Shroom, b: Shroom) bool {
    const d = Shroom.planDistance(a.center, b.center);
    if (d >= a.cap_reach + b.cap_reach + s.cap_margin) return false;
    // Wholly under `a`'s cap, clear of its stem.
    return !(b.topY() <= a.undersideY() - s.cap_margin and d >= a.stem_reach + b.reach() + s.stem_margin);
}

/// Whether something at `at` reaching `reach` and topping out at `top_y`
/// is in a big shroom's way: within its stem's reach, or under its cap
/// without room.
fn blocked(s: Settings, bigs: []const Shroom, at: Vec3, reach: f32, top_y: f32) bool {
    for (bigs) |b| {
        const d = Shroom.planDistance(b.center, at);
        if (d < b.stem_reach + reach + s.stem_margin) return true;
        if (d < b.cap_reach + reach and top_y > b.undersideY() - s.cap_margin) return true;
    }
    return false;
}

/// Own cell `i`'s big shroom, if it rolled one that fits.
fn bigFor(s: Settings, chunk: Chunk, i: usize, edits: anytype) ?Shroom {
    const cell = chunk.cells[i].hex();
    const wanted = rolls(s, cell);
    var rng = bigRng(s, cell);
    for (wanted) |_| _ = rng.unit(); // the rolls
    const parts: CellParts = .of(s, chunk, i, edits);
    for (big_ages, wanted) |age, want| {
        if (want) return fitAge(s, chunk, edits, &parts, age, &rng) orelse continue;
    }
    return null;
}

/// An own cell's parts as generated, and seen from above.
const CellParts = struct {
    cell: Hex,
    parts: [Part.per_cell]Part,
    plans: [Part.per_cell]Part,
    /// Running plan areas: entry `k` is the area of parts `0..k`.
    areas: [Part.per_cell]f32,

    fn of(s: Settings, chunk: Chunk, i: usize, edits: anytype) CellParts {
        const tris = chunk.cellTris(i);
        var c: CellParts = .{ .cell = chunk.cells[i].hex(), .parts = undefined, .plans = undefined, .areas = undefined };
        var total: f32 = 0;
        for (&c.parts, &c.plans, &c.areas, 0..) |*p, *flat, *a, k| {
            p.* = asGenerated(s, .of(tris, @intCast(k)), edits);
            flat.* = p.*;
            for (flat.corners[0..flat.n]) |*corner| corner.y = 0;
            total += flat.area();
            a.* = total;
        }
        return c;
    }
};

/// A big shroom of `age` on a cell, from up to `tries` spots drawn over its
/// parts by area seen from above, each at its drawn size and then once smaller.
fn fitAge(s: Settings, chunk: Chunk, edits: anytype, c: *const CellParts, age: Age, rng: *Rng) ?Shroom {
    const sp = Species.of(s.species);
    for (0..s.tries) |_| {
        const pick = rng.unit() * c.areas[Part.per_cell - 1];
        const k = for (c.areas, 0..) |a, k| {
            if (pick < a) break k;
        } else Part.per_cell - 1;
        const at = c.plans[k].uniformAt(c.plans[k].fan(), rng.unit(), rng.unit(), rng.unit());
        const size = rng.unit();
        for ([_]f32{ size, size * s.size_step }) |sz| {
            if (place(s, sp, age, chunk, edits, c.cell, @intCast(k), &c.parts[k], &c.plans[k], at, sz, rng)) |b| return b;
        }
    }
    return null;
}

/// A big shroom of `age` at plan point `at` of part `index`, if it fits.
fn place(s: Settings, sp: *const Species, age: Age, chunk: Chunk, edits: anytype, cell: Hex, index: u8, part: *const Part, plan: *const Part, at: Vec3, size: f32, rng: *Rng) ?Shroom {
    const sh = sp.shape(age);
    const n = part.normal();
    if (n.y < @cos(std.math.degreesToRadians(sh.max_slope))) return null;
    var d = dims(sh, sp.spread, size, rng);
    const edges = plan.inward(Vec3.up);
    if (!plan.insideBy(&edges, at, d.stem + s.stem_margin)) return null;
    const base: Vec3 = .{ .x = at.x, .y = heightOn(part, n, at.x, at.z), .z = at.z };
    const high = groundUnder(s, chunk, edits, base, d.cap) orelse return null;
    const need = high + sh.clearance - base.y;
    if (need > d.under) {
        if (need > sh.raise_to) return null;
        d.top += need - d.under;
        d.under = need;
    }
    const stem = stemOutline(sh.stem_jitter, d.stem, rng) orelse return null;
    return .{
        .species = s.species,
        .age = age,
        .cell = cell,
        .part = index,
        .center = base,
        .stem = stem,
        .stem_reach = d.stem,
        .cap_reach = d.cap,
        .cap_turn = rng.range(.{ 0, std.math.pi / 3.0 }),
        .underside = d.under,
        .top = d.top,
        .sink = d.stem * tanOf(n),
        .shade = rng.range(sp.shade),
    };
}

/// `part` as generated: each corner on a dug cell back at its original height.
fn asGenerated(s: Settings, part: Part, edits: anytype) Part {
    var p = part;
    for (p.corners[0..p.n]) |*c| {
        if (edits.original(Hex.fromWorld(c.x, c.z, s.hex_size))) |h| c.y = h;
    }
    return p;
}

/// The highest ground a cap of `reach` centred over `at` can be over: the
/// highest height (as generated) of the cells whose hexagons it reaches.
/// @returns {?f32} null if it reaches a cell that isn't an own cell of `chunk`.
fn groundUnder(s: Settings, chunk: Chunk, edits: anytype, at: Vec3, reach: f32) ?f32 {
    // A hexagon's farthest point is `hex_size` from its centre, and cells
    // `d` steps apart have centres at least `1.5·d·hex_size` apart.
    const far = reach + s.hex_size;
    const own = Hex.fromWorld(at.x, at.z, s.hex_size);
    const rings: u32 = @intFromFloat(@ceil((far + s.hex_size) / (1.5 * s.hex_size)));
    var buf: [Hex.rangeCount(max_rings)]Hex = undefined;
    std.debug.assert(rings <= max_rings);
    var high: f32 = -std.math.inf(f32);
    for (Hex.spiral(own, rings, &buf)) |h| {
        const c = h.toWorld(s.hex_size);
        if (std.math.hypot(c[0] - at.x, c[1] - at.z) > far) continue;
        if (hexagonDistance(c, s.hex_size, at) > reach) continue;
        if (!h.toLowerRes(s.chunk_radius).eql(chunk.coord)) return null;
        const height = edits.original(h) orelse chunk.cells[cellIndex(chunk, h).?].height;
        high = @max(high, height);
    }
    return high;
}

/// Distance seen from above from `p` to the (flat-topped) hexagon of `size`
/// centred at `c`: 0 inside it.
fn hexagonDistance(c: [2]f32, size: f32, p: Vec3) f32 {
    var corners: [6][2]f32 = undefined;
    for (&corners, 0..) |*k, i| {
        const a = std.math.pi / 3.0 * @as(f32, @floatFromInt(i));
        k.* = .{ c[0] + size * @cos(a), c[1] + size * @sin(a) };
    }
    var inside = true;
    var nearest = std.math.inf(f32);
    for (corners, 0..) |a, i| {
        const b = corners[(i + 1) % 6];
        const ex = b[0] - a[0];
        const ez = b[1] - a[1];
        const px = p.x - a[0];
        const pz = p.z - a[1];
        // The corners turn one way round the centre: the point is inside
        // while it's on the centre's side of every edge.
        if ((ex * pz - ez * px) * (ex * (c[1] - a[1]) - ez * (c[0] - a[0])) < 0) inside = false;
        const t = std.math.clamp((px * ex + pz * ez) / (ex * ex + ez * ez), 0, 1);
        nearest = @min(nearest, std.math.hypot(px - t * ex, pz - t * ez));
    }
    return if (inside) 0 else nearest;
}

/// Rings `groundUnder` searches at most: enough for a cap of up to 1.5
/// hex sizes (the largest the species draws).
const max_rings = 4;
comptime {
    for (Species.steinsopp.ages) |a| std.debug.assert(a.cap_reach[1] <= 1.5 * world.hex_size);
}

fn cellIndex(chunk: Chunk, h: Hex) ?usize {
    for (chunk.cells, 0..) |c, i| if (c.hex().eql(h)) return i;
    return null;
}

/// Height of `part`'s plane over world point `x`, `z`.
/// @param n {Vec3} its `normal`.
fn heightOn(part: *const Part, n: Vec3, x: f32, z: f32) f32 {
    const c = part.corners[0];
    return c.y - (n.x * (x - c.x) + n.z * (z - c.z)) / n.y;
}

/// The tangent of the slope of a plane with unit normal `n`.
fn tanOf(n: Vec3) f32 {
    return @sqrt(@max(0, 1 - n.y * n.y)) / n.y;
}

/// One shroom's measures, from its size draw.
const Dims = struct { top: f32, cap: f32, stem: f32, under: f32 };

fn dims(sh: *const Species.Shape, spread: f32, size: f32, rng: *Rng) Dims {
    const near = struct {
        fn at(r: *Rng, t: f32, w: f32) f32 {
            return std.math.clamp(t + (r.unit() - 0.5) * w, 0, 1);
        }
    }.at;
    const top = std.math.lerp(sh.top[0], sh.top[1], near(rng, size, spread));
    const cap = std.math.lerp(sh.cap_reach[0], sh.cap_reach[1], near(rng, size, spread));
    const stem = cap / rng.range(sh.cap_per_stem);
    const under = switch (sh.underside) {
        .of_top => |f| top * rng.range(f),
        .metres => |m| std.math.lerp(m[0], m[1], near(rng, size, spread)),
    };
    return .{ .top = top, .cap = cap, .stem = stem, .under = @min(under, top * (1 - min_cap_height)) };
}

/// A random stem outline of `reach`, level, counter-clockwise round world
/// up: convex, six different side lengths, its farthest corner exactly
/// `reach` out. Null if `outline_attempts` tries found none.
/// @param jitter {[2]f32} the age's `stem_jitter`.
pub fn stemOutline(jitter: [2]f32, reach: f32, rng: *Rng) ?[6]Vec3 {
    const turn = rng.range(.{ 0, std.math.tau });
    for (0..outline_attempts) |_| {
        var o: [6][2]f32 = undefined;
        var far: f32 = 0;
        for (&o, 0..) |*p, i| {
            const a = turn + std.math.pi / 3.0 * @as(f32, @floatFromInt(i)) + rng.range(.{ -jitter[0], jitter[0] });
            const r = rng.range(.{ 1 - jitter[1], 1 + jitter[1] });
            p.* = .{ @cos(a) * r, @sin(a) * r };
            far = @max(far, r);
        }
        if (!stones.isConvex(o) or !stones.sidesDiffer(o, min_side_difference * far)) continue;
        // (u, v) counter-clockwise → world (x, z) with v along −z, as
        // `stones` maps its plane (e2 = up × e1).
        var out: [6]Vec3 = undefined;
        for (&out, o) |*w, p| w.* = .{ .x = p[0] / far * reach, .y = 0, .z = -p[1] / far * reach };
        return out;
    }
    return null;
}

/// Appends one part's infants to `out`.
/// @param part {Part} as it is now: it touches no edited cell.
/// @param part_stones {[]const Stone} the part's stones.
/// @param bigs {[]const Shroom} every big shroom of the chunk (`big`).
fn infants(s: Settings, part: Part, cell: Hex, index: u8, part_stones: []const Stone, bigs: []const Shroom, gpa: std.mem.Allocator, out: *std.ArrayListUnmanaged(Shroom)) error{OutOfMemory}!void {
    const sp = Species.of(s.species);
    const sh = sp.shape(.infant);
    const up = part.normal();
    if (up.y < @cos(std.math.degreesToRadians(sh.max_slope))) return;
    const fan = part.fan();
    const area = fan[part.n - 3];
    if (!(area > 0)) return;
    const mid = part.centroid();
    const target = level(s, mid.x, mid.z) * s.max_cover * area;
    if (!(target > 0)) return;

    const edges = part.inward(up);
    const e1 = part.corners[1].sub(part.corners[0]).normalize();
    const e2 = up.cross(e1);
    var rng = Rng.init(s.seed, cell, index);
    const first = out.items.len;
    var covered: f32 = 0;
    var fails: u32 = 0;
    while (covered < target and fails < s.attempts) {
        const size = std.math.pow(f32, rng.unit(), s.small_bias);
        const margin = rng.range(.{ 0, s.max_margin });
        const placed = out.items[first..];
        const Spot = union(enum) { beside: struct { *const Shroom, Vec3 }, at: Vec3 };
        const spot: Spot = if (placed.len > 0 and rng.unit() < s.clump) beside: {
            const angle = rng.range(.{ 0, std.math.tau });
            break :beside .{ .beside = .{ &placed[rng.index(placed.len)], e1.scale(@cos(angle)).add(e2.scale(@sin(angle))) } };
        } else .{ .at = part.uniformAt(fan, rng.unit(), rng.unit(), rng.unit()) };
        const fit: ?struct { Dims, Vec3 } = for ([_]f32{ size, size * s.size_step }) |sz| {
            const d = dims(sh, sp.spread, sz, &rng);
            const reach = @max(d.cap, d.stem);
            const p = switch (spot) {
                .beside => |b| b[0].center.add(b[1].scale(b[0].reach() + reach + margin + clump_slack)),
                .at => |p| p,
            };
            if (part.insideBy(&edges, p, reach) and clearOf(part_stones, placed, p, reach, margin) and
                !blocked(s, bigs, p, reach, p.y + d.top)) break .{ d, p };
        } else null;
        const d, const p = fit orelse {
            fails += 1;
            continue;
        };
        const stem = stemOutline(sh.stem_jitter, d.stem, &rng) orelse {
            fails += 1;
            continue;
        };
        fails = 0;
        covered += hexagon_area * d.cap * d.cap;
        try out.append(gpa, .{
            .species = s.species,
            .age = .infant,
            .cell = cell,
            .part = index,
            .center = p,
            .stem = stem,
            .stem_reach = d.stem,
            .cap_reach = d.cap,
            .cap_turn = rng.range(.{ 0, std.math.pi / 3.0 }),
            .underside = d.under,
            .top = d.top,
            .sink = d.stem * tanOf(up),
            .shade = rng.range(sp.shade),
        });
    }
}

/// Whether an infant at `p` of `reach` and `margin` keeps clear of the
/// part's stones and the infants already in it.
fn clearOf(part_stones: []const Stone, placed: []const Shroom, p: Vec3, reach: f32, margin: f32) bool {
    for (part_stones) |o| {
        if (p.sub(o.center).length() < reach + o.reach + @max(margin, o.margin)) return false;
    }
    for (placed) |o| {
        if (p.sub(o.center).length() < reach + o.reach() + margin) return false;
    }
    return true;
}

const testing = std.testing;
const test_data = @import("test_data.zig");

const NoEdits = struct {
    pub fn edited(_: NoEdits, _: Hex) bool {
        return false;
    }
    pub fn original(_: NoEdits, _: Hex) ?f32 {
        return null;
    }
};

/// One dug cell; `height` is its height before the dig.
const OneDig = struct {
    cell: Hex,
    height: f32,
    pub fn edited(d: OneDig, h: Hex) bool {
        return h.eql(d.cell);
    }
    pub fn original(d: OneDig, h: Hex) ?f32 {
        return if (h.eql(d.cell)) d.height else null;
    }
};

const Built = struct {
    stones: std.ArrayListUnmanaged(Stone) = .empty,
    shrooms: std.ArrayListUnmanaged(Shroom) = .empty,

    fn of(chunk: Chunk, edits: anytype) !Built {
        var b: Built = .{};
        errdefer b.deinit();
        try stones.forChunk(.{}, chunk, edits, testing.allocator, &b.stones);
        try forChunk(.{}, chunk, edits, &b.stones, testing.allocator, &b.shrooms);
        return b;
    }

    fn deinit(b: *Built) void {
        b.stones.deinit(testing.allocator);
        b.shrooms.deinit(testing.allocator);
    }
};

fn isBig(sh: Shroom) bool {
    return sh.age != .infant;
}

test "stems: convex, counter-clockwise from above, six different sides; older ones vary more" {
    var spread: [4]f32 = @splat(0);
    for (Species.steinsopp.ages, 0..) |a, k| {
        var made: usize = 0;
        for (0..300) |i| {
            var rng = Rng.init(11, .{ .q = @intCast(i), .r = @intCast(k) }, 0);
            const o = stemOutline(a.stem_jitter, 0.5, &rng) orelse continue;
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

test "rarity: infants' patches are common, then youth, adults, ancients" {
    const s: Settings = .{};
    // 40 chunks' worth of cells.
    var buf: [Hex.rangeCount(40)]Hex = undefined;
    const cells = Hex.spiral(.zero, 40, &buf);
    var first: [big_ages.len]f32 = @splat(0);
    var patch: f32 = 0;
    for (cells) |c| {
        const at = c.toWorld(s.hex_size);
        if (level(s, at[0], at[1]) > 0) patch += 1;
        for (rolls(s, c), 0..) |r, k| if (r) {
            first[k] += 1;
            break;
        };
    }
    const per_chunk = @as(f32, @floatFromInt(Hex.rangeCount(s.chunk_radius))) / @as(f32, @floatFromInt(cells.len));
    // In patches: some open ground, mostly not.
    try testing.expect(patch / @as(f32, @floatFromInt(cells.len)) > 0.1 and patch / @as(f32, @floatFromInt(cells.len)) < 0.5);
    const youth = first[2] * per_chunk;
    const adult = first[1] * per_chunk;
    const ancient = first[0] * per_chunk;
    try testing.expect(youth > adult and adult > ancient and ancient > 0);
    // Rolled, before any spot is tried. Fewer fit (see the next test), for
    // about 6 youth, 1.5 adults and 1/3 of an ancient a chunk.
    try testing.expect(youth > 5 and youth < 12);
    try testing.expect(adult > 1.2 and adult < 3.5);
    try testing.expect(ancient > 0.8 and ancient < 2);
}

test "the older the shroom, the fewer cells it fits" {
    const s: Settings = .{};
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var fits: [big_ages.len]usize = @splat(0);
    for (big_ages, &fits) |age, *n| {
        for (chunk.cells, 0..) |c, i| {
            var rng = Rng.init(99, c.hex(), 0);
            if (fitAge(s, chunk, NoEdits{}, &CellParts.of(s, chunk, i, NoEdits{}), age, &rng) != null) n.* += 1;
        }
    }
    // Ancients need a cell well inside the chunk with a big top, and room
    // over the ground round it; about a quarter of cells.
    try testing.expect(fits[0] > 15 and fits[0] < fits[1] and fits[1] < fits[2]);
}

test "the fixture's shrooms: the same each build, where their rules allow" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var a = try Built.of(chunk, NoEdits{});
    defer a.deinit();
    var b = try Built.of(chunk, NoEdits{});
    defer b.deinit();
    try testing.expectEqualSlices(Shroom, a.shrooms.items, b.shrooms.items);
    try testing.expectEqualSlices(Stone, a.stones.items, b.stones.items);

    const s: Settings = .{};
    const sp = Species.of(s.species);
    var counts: [4]usize = @splat(0);
    for (a.shrooms.items, 0..) |sh, i| {
        counts[@backingInt(sh.age)] += 1;
        const shape = sp.shape(sh.age);
        const part = Part.of(chunk.cellTris(cellIndex(chunk, sh.cell).?), sh.part);
        const n = part.normal();
        try testing.expect(n.y >= @cos(std.math.degreesToRadians(shape.max_slope)) - 1e-6);
        // On the part, upright.
        try testing.expectApproxEqAbs(heightOn(&part, n, sh.center.x, sh.center.z), sh.center.y, 1e-3);
        try testing.expectApproxEqAbs(sh.stem_reach * tanOf(n), sh.sink, 1e-5);
        try testing.expect(sh.underside < sh.top and sh.underside > 0);
        try testing.expect(sh.cap_reach >= shape.cap_reach[0] and sh.cap_reach <= shape.cap_reach[1]);
        if (isBig(sh)) {
            var flat = part;
            for (flat.corners[0..flat.n]) |*c| c.y = 0;
            const edges = flat.inward(Vec3.up);
            try testing.expect(flat.insideBy(&edges, sh.center, sh.stem_reach + s.stem_margin - 1e-4));
            const high = groundUnder(s, chunk, NoEdits{}, sh.center, sh.cap_reach).?;
            try testing.expect(sh.undersideY() >= high + shape.clearance - 1e-4);
            for (a.shrooms.items[i + 1 ..]) |o| {
                if (!isBig(o)) continue;
                const older, const younger = if (@backingInt(sh.age) >= @backingInt(o.age)) .{ sh, o } else .{ o, sh };
                try testing.expect(!conflict(s, older, younger));
            }
        } else {
            try testing.expect(part.insideBy(&part.inward(n), sh.center, sh.reach() * 0.999));
            for (a.stones.items) |st| {
                if (st.cell.eql(sh.cell) and st.part == sh.part)
                    try testing.expect(sh.center.sub(st.center).length() >= sh.reach() + st.reach - 1e-4);
            }
        }
    }
    // Every stone and infant is out of the big shrooms' way.
    var bigs: std.ArrayListUnmanaged(Shroom) = .empty;
    defer bigs.deinit(testing.allocator);
    for (a.shrooms.items) |sh| if (isBig(sh)) try bigs.append(testing.allocator, sh);
    for (a.stones.items) |st| try testing.expect(!blocked(s, bigs.items, st.center, st.reach, st.center.add(st.up.scale(st.height)).y));
    for (a.shrooms.items) |sh| if (!isBig(sh)) try testing.expect(!blocked(s, bigs.items, sh.center, sh.reach(), sh.topY()));
    try testing.expect(counts[0] > 20);
    try testing.expect(counts[1] + counts[2] + counts[3] > 2);
}

/// `chunk` with `cell` dug `depth` lower, as apicult would build it: every
/// vertex on the cell's top drops. Free with `testing.allocator`.
fn dugCopy(chunk: Chunk, cell: Hex, depth: f32) !struct { Chunk, []Chunk.Cell, []Chunk.Tri } {
    const cells = try testing.allocator.alloc(Chunk.Cell, chunk.cells.len);
    errdefer testing.allocator.free(cells);
    const tris = try testing.allocator.alloc(Chunk.Tri, chunk.tris.len);
    for (cells, chunk.cells) |*c, o| {
        c.* = o;
        if (o.hex().eql(cell)) c.height -= depth;
    }
    for (tris, chunk.tris) |*t, o| {
        t.* = o;
        for ([_]*Vec3{ &t.a, &t.b, &t.c }) |v| {
            if (Hex.fromWorld(v.x, v.z, world.hex_size).eql(cell)) v.y -= depth;
        }
    }
    var dug = chunk;
    dug.cells = cells;
    dug.tris = tris;
    return .{ dug, cells, tris };
}

test "a dig only takes away: the shrooms and stones whose parts touch it" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var before = try Built.of(chunk, NoEdits{});
    defer before.deinit();
    const s: Settings = .{};
    // Dig each big shroom's cell and its neighbours.
    var digs: std.ArrayListUnmanaged(Hex) = .empty;
    defer digs.deinit(testing.allocator);
    for (before.shrooms.items) |sh| if (isBig(sh)) {
        try digs.append(testing.allocator, sh.cell);
        for (sh.cell.neighbors()) |n| if (cellIndex(chunk, n) != null) try digs.append(testing.allocator, n);
    };
    try testing.expect(digs.items.len > 0);
    var cleared: usize = 0;
    for (digs.items) |cell| {
        const height = chunk.cells[cellIndex(chunk, cell).?].height;
        const dug, const cells, const tris = try dugCopy(chunk, cell, 1);
        defer testing.allocator.free(cells);
        defer testing.allocator.free(tris);
        const edit: OneDig = .{ .cell = cell, .height = height };
        var after = try Built.of(dug, edit);
        defer after.deinit();
        // What's left is what was there, less what stood on parts touching the dig.
        var expect: std.ArrayListUnmanaged(Shroom) = .empty;
        defer expect.deinit(testing.allocator);
        for (before.shrooms.items) |sh| {
            if (touches(s, chunk, sh.cell, sh.part, edit)) cleared += 1 else try expect.append(testing.allocator, sh);
        }
        try testing.expectEqualSlices(Shroom, expect.items, after.shrooms.items);
        var expect_stones: std.ArrayListUnmanaged(Stone) = .empty;
        defer expect_stones.deinit(testing.allocator);
        for (before.stones.items) |st| {
            if (!touches(s, chunk, st.cell, st.part, edit)) try expect_stones.append(testing.allocator, st);
        }
        try testing.expectEqualSlices(Stone, expect_stones.items, after.stones.items);
    }
    try testing.expect(cleared > 0);
}

test "clearedBy: a dig clears the shrooms whose parts touch it, as a fresh build drops them" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var terrain: Terrain = .init(testing.allocator, world.chunk_radius, world.hex_size);
    defer terrain.deinit();
    try terrain.insert(chunk);
    var b = try Built.of(chunk, NoEdits{});
    defer b.deinit();
    const s: Settings = .{};
    for (b.shrooms.items) |sh| {
        try testing.expect(clearedBy(s, &terrain, sh.cell, sh));
        for (sh.cell.neighbors()) |n| {
            const edit: OneDig = .{ .cell = n, .height = 0 };
            try testing.expectEqual(touches(s, chunk, sh.cell, sh.part, edit), clearedBy(s, &terrain, n, sh));
        }
        try testing.expect(!clearedBy(s, &terrain, sh.cell.add(.{ .q = 2, .r = 0 }), sh));
    }
}
