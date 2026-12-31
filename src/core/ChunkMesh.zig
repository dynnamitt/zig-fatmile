//! A chunk's renderable triangles, as flat vertex arrays ready for a GPU
//! upload: terrain tris coloured by biome and height with the sun's light baked in per
//! triangle, and per vertex its distances to the four edges of the gap quad
//! it lies in, from which the terrain shader outlines every gap quad.
//! Faces stay clean. With `Style.toon` the light comes in three tones by
//! facing (top, side, shadow) instead of smoothly from the sun.
const std = @import("std");
const Chunk = @import("Chunk.zig");
const Hex = @import("Hex.zig");
const geom = @import("geom");
const Vec3 = geom.Vec3;
const Aabb = @import("Aabb.zig");
const Biomes = @import("Biomes.zig");
const palette = @import("palette.zig");
const world = @import("world.zig");
const sky = @import("sky.zig");
const ChunkMesh = @This();

/// Edge distance on faces and junction tris: far past any line width.
pub const no_rim = 1e3;
/// The colour's alpha byte: the aligned flag (`colors`).
pub const plain_alpha: u8 = 0xFF;
pub const aligned_alpha: u8 = 0x00;
/// The toon tones (`Style.toon`): tops, sides facing the sun's bearing, and
/// sides facing away (no darker than `Style.ambient`, so lines stay readable).
pub const toon_top: f32 = 0.9;
pub const toon_side: f32 = 0.72;
pub const toon_shadow: f32 = 0.55;
/// The least upward part of a normal that still makes a top (about 25° off level).
const toon_top_min_y: f32 = 0.9;

pub const Style = struct {
    /// Height that maps to the top of the colour ramp.
    max_height: f32 = world.max_height,
    /// Direction towards the sun; baked into vertex colours. The sky draws
    /// its disc there.
    sun: Vec3 = sky.sun,
    /// Light on faces turned away from the sun.
    ambient: f32 = 0.55,
    /// Which biome each cell lies in: the ground's hue. It depends on the
    /// world's seed.
    biomes: Biomes = .{},
    /// Banded toon light (`toon_top`, `toon_side`, `toon_shadow`) instead
    /// of the smooth one.
    toon: bool = false,

    /// A tri's colour: `biome`'s ground colour at `height`, lit by the sun on
    /// a surface facing unit `normal`.
    pub fn color(s: Style, biome: Biomes.Biome, height: f32, normal: Vec3) u32 {
        return geom.color.shade(s.groundColor(biome, height), s.light(normal));
    }

    /// `biome`'s ground colour at `height`, unlit.
    fn groundColor(s: Style, biome: Biomes.Biome, height: f32) u32 {
        return palette.ground(biome, height / s.max_height);
    }

    /// The ground's colour under `prop`, a `Stone` or a `Shroom`, unlit.
    pub fn groundUnder(s: Style, prop: anytype) u32 {
        return s.groundColor(s.biomes.ofPart(prop.cell, prop.part), prop.center.y);
    }

    /// The light on a surface facing unit `normal`, as a fraction (`0..1`):
    /// the one lighting rule, for the terrain and what lies on it. With
    /// `toon`, a top (`toon_top_min_y`) gets `toon_top`, any other face
    /// `toon_side` if it faces the sun's bearing, else `toon_shadow`.
    /// @param normal {Vec3} unit normal of the surface.
    /// @returns {f32} the light.
    pub fn light(s: Style, normal: Vec3) f32 {
        if (!s.toon) return s.ambient + (1 - s.ambient) * @max(0, normal.dot(s.sun.normalize()));
        if (normal.y >= toon_top_min_y) return toon_top;
        return if (normal.x * s.sun.x + normal.z * s.sun.z > 0) toon_side else toon_shadow;
    }

    /// The light on a leaf or needle card lit as if facing `normal`: with
    /// `toon` always `toon_side`, so cards turned to the eye keep one tone.
    /// @param normal {Vec3} the unit normal it is lit by.
    /// @returns {f32} the light.
    pub fn cardLight(s: Style, normal: Vec3) f32 {
        return if (s.toon) toon_side else s.light(normal);
    }

    /// The colour of `cell`'s face (flat and level) at `height`.
    pub fn faceColor(s: Style, cell: Hex, height: f32) u32 {
        return s.color(s.biomes.at(cell), height, Vec3.up);
    }
};

/// 3 floats per vertex.
positions: []f32,
/// RGBA bytes per vertex. The alpha byte isn't transparency: it is the
/// aligned flag, 0x00 on the tris of an aligned gap quad or junction, else
/// 0xFF; so the terrain's shader must not use it as alpha (an alpha test or
/// blend would drop the aligned tris). A gap quad is
/// aligned when its two cells' heights are exactly equal and one of them is
/// edited, a junction when its three cells' are and one is edited; level
/// cells straight from the generator never are.
colors: []u8,
/// 2 floats per vertex (a GPU texcoord). On a gap quad: the distances in
/// metres to the quad's two rim edges (the owning cell's, then its
/// neighbour's); elsewhere `no_rim` twice.
rims: []f32,
/// 2 floats per vertex (the second GPU texcoord): likewise, to the quad's
/// two bridge edges, which cross the gap.
bridges: []f32,

/// A gap quad's edges: its two rims (each along one cell's side), then its
/// two bridges. Each lies wholly in one of the quad's two tris.
const Edges = [4][2]Vec3;

pub fn vertexCount(m: ChunkMesh) usize {
    return m.positions.len / 3;
}

/// The box round every vertex, for frustum culling.
/// @returns {Aabb} the bounds; `Aabb.empty` for a mesh with no vertices.
pub fn bounds(m: ChunkMesh) Aabb {
    return .ofPositions(m.positions);
}

/// The mesh of `chunk`'s own triangles.
/// @param chunk {Chunk} the parsed chunk.
/// @param edits {anytype} has `fn edited(Hex) bool` (`Edits`), for the aligned flag.
/// @param style {Style} colours and light.
/// @returns {ChunkMesh} every tri of `chunk.tris`; free with `deinit`.
pub fn build(allocator: std.mem.Allocator, chunk: Chunk, edits: anytype, style: Style) error{OutOfMemory}!ChunkMesh {
    var w: Writer = try .init(allocator, chunk.tris.len, style);
    for (0..chunk.cells.len) |i| w.run(chunk.cellTris(i), Chunk.face_tris, Chunk.quad_tris, edits);
    std.debug.assert(w.n == chunk.tris.len);
    return w.mesh;
}

/// One mesh of the seam tris whose key is in `mask`, back to back: gap
/// quads and junctions only, no faces. Rebuild it when the mask changes (a
/// neighbour loads or unloads), rather than keeping a mesh per group.
/// @param chunk {*const Chunk} the carrier, whose seam tris these are.
/// @param mask {Chunk.SeamMask} bit `i` takes the tris keyed `chunk.groups()[i]`,
///   e.g. from `Chunk.drawnSeams`.
/// @param edits {anytype} has `fn edited(Hex) bool` (`Edits`), for the aligned flag.
/// @param style {Style} colours and light.
/// @returns {ChunkMesh} those tris, none if `mask` is 0; free with `deinit`.
pub fn buildSeams(allocator: std.mem.Allocator, chunk: *const Chunk, mask: Chunk.SeamMask, edits: anytype, style: Style) error{OutOfMemory}!ChunkMesh {
    var n: usize = 0;
    for (chunk.seam_keys) |k| {
        if (inMask(chunk, mask, k)) n += 1;
    }
    var w: Writer = try .init(allocator, n, style);
    var it = chunk.ringIterator();
    while (it.next()) |item| {
        // A ring cell's quads share one key, so pairs stay whole.
        const nq = item.cell.n_quad_tris;
        if (nq > 0 and inMask(chunk, mask, item.keys[0])) w.run(item.tris[0..nq], 0, nq, edits);
        for (item.keys[nq..], nq..) |k, j| {
            if (inMask(chunk, mask, k)) w.run(item.tris[j..][0..1], 0, 0, edits);
        }
    }
    std.debug.assert(w.n == n);
    return w.mesh;
}

fn inMask(chunk: *const Chunk, mask: Chunk.SeamMask, key: Chunk.SeamKey) bool {
    const i = chunk.groupOf(key) orelse return false;
    return mask & (@as(Chunk.SeamMask, 1) << @intCast(i)) != 0;
}

pub fn deinit(m: ChunkMesh, allocator: std.mem.Allocator) void {
    allocator.free(m.positions);
    allocator.free(m.colors);
    allocator.free(m.rims);
    allocator.free(m.bridges);
}

/// The edges of a gap quad (`Chunk.quadCorners`): its rims `d`–`a` and
/// `b`–`c`, then its bridges `a`–`b` and `c`–`d`.
fn quadEdges(pair: [2]Chunk.Tri) Edges {
    const a, const b, const c, const d = Chunk.quadCorners(pair);
    return .{ .{ d, a }, .{ b, c }, .{ a, b }, .{ c, d } };
}

/// The cell whose hexagon holds `p`, seen from above.
fn cellAt(p: Vec3) Hex {
    return .fromWorld(p.x, p.z, world.hex_size);
}

fn editedAt(edits: anytype, p: Vec3) bool {
    return edits.edited(cellAt(p));
}

/// A gap quad's two cells are level (exactly) and one of them is dug.
fn quadAligned(pair: [2]Chunk.Tri, edits: anytype) bool {
    const a, const b, _, _ = Chunk.quadCorners(pair);
    return a.y == b.y and (editedAt(edits, a) or editedAt(edits, b));
}

/// A junction's three cells are level (exactly) and one of them is dug.
fn junctionAligned(t: Chunk.Tri, edits: anytype) bool {
    return t.a.y == t.b.y and t.b.y == t.c.y and (editedAt(edits, t.a) or editedAt(edits, t.b) or editedAt(edits, t.c));
}

/// Distance from `p` to the line through `l[0]` and `l[1]`.
fn lineDistance(p: Vec3, l: [2]Vec3) f32 {
    const dir = l[1].sub(l[0]);
    const len = dir.length();
    return if (len == 0) p.sub(l[0]).length() else p.sub(l[0]).cross(dir).length() / len;
}

/// A triangle wound counter-clockwise seen from above (GL's front face), and
/// its unit normal, which then points up. The generator's tris don't all
/// wind the same way, and the GPU culls triangles facing away.
const UpTri = struct { tri: Chunk.Tri, normal: Vec3 };

fn upFacing(t: Chunk.Tri) UpTri {
    const n = t.b.sub(t.a).cross(t.c.sub(t.a));
    if (n.y >= 0) return .{ .tri = t, .normal = n.normalize() };
    return .{ .tri = .{ .a = t.a, .b = t.c, .c = t.b }, .normal = n.scale(-1).normalize() };
}

const Writer = struct {
    mesh: ChunkMesh,
    style: Style,
    n: usize = 0,
    /// The last cell whose biome was looked up, and that biome: tris in a row
    /// mostly share it.
    last: ?struct { cell: Hex, biome: Biomes.Biome } = null,

    fn init(allocator: std.mem.Allocator, n_tris: usize, style: Style) error{OutOfMemory}!Writer {
        const n = n_tris * 3;
        const positions = try allocator.alloc(f32, n * 3);
        errdefer allocator.free(positions);
        const colors = try allocator.alloc(u8, n * 4);
        errdefer allocator.free(colors);
        const rims = try allocator.alloc(f32, n * 2);
        errdefer allocator.free(rims);
        const bridges = try allocator.alloc(f32, n * 2);
        return .{ .mesh = .{ .positions = positions, .colors = colors, .rims = rims, .bridges = bridges }, .style = style };
    }

    /// The biome that colours `t` (`Biomes.cellOf`).
    fn biomeOf(w: *Writer, t: Chunk.Tri) Biomes.Biome {
        const cell = Biomes.cellOf(&.{ t.a, t.b, t.c });
        if (w.last) |l| if (l.cell.eql(cell)) return l.biome;
        const biome = w.style.biomes.at(cell);
        w.last = .{ .cell = cell, .biome = biome };
        return biome;
    }

    /// Writes a run of tris: `faces` face tris, then `quad_tris` gap-quad
    /// tris in `[a,b,c], [a,c,d]` pairs, then junction tris.
    /// Heights come from vertex y: ring cells have no `Cell` record.
    fn run(w: *Writer, tris: []align(1) const Chunk.Tri, faces: usize, quad_tris: usize, edits: anytype) void {
        const quads = tris[faces..][0..quad_tris];
        for (tris, 0..) |t, i| {
            const up = upFacing(t);
            const avg = (t.a.y + t.b.y + t.c.y) / 3;
            // The gap quad the tri is half of, if it is.
            const pair: ?[2]Chunk.Tri = if (i >= faces and i < faces + quad_tris) quads[(i - faces) & ~@as(usize, 1) ..][0..2].* else null;
            const edges: ?Edges = if (pair) |q| quadEdges(q) else null;
            const aligned = if (pair) |q| quadAligned(q, edits) else i >= faces and junctionAligned(t, edits);
            w.tri(up, w.style.color(w.biomeOf(t), avg, up.normal), edges, aligned);
        }
    }

    /// `edges`: the gap quad's edges if the tri is half of one. Each vertex's
    /// distances come from its own position, so winding doesn't matter.
    fn tri(w: *Writer, up: UpTri, color: u32, edges: ?Edges, aligned: bool) void {
        for ([_]Vec3{ up.tri.a, up.tri.b, up.tri.c }, 0..) |v, k| {
            const i = w.n * 3 + k;
            w.mesh.positions[i * 3 ..][0..3].* = .{ v.x, v.y, v.z };
            std.mem.writeInt(u32, w.mesh.colors[i * 4 ..][0..4], color, .big); // RGBA byte order
            w.mesh.colors[i * 4 + 3] = if (aligned) aligned_alpha else plain_alpha;
            const e = edges orelse {
                w.mesh.rims[i * 2 ..][0..2].* = @splat(no_rim);
                w.mesh.bridges[i * 2 ..][0..2].* = @splat(no_rim);
                continue;
            };
            w.mesh.rims[i * 2 ..][0..2].* = .{ lineDistance(v, e[0]), lineDistance(v, e[1]) };
            w.mesh.bridges[i * 2 ..][0..2].* = .{ lineDistance(v, e[2]), lineDistance(v, e[3]) };
        }
        w.n += 1;
    }
};

const testing = std.testing;
const test_data = @import("test_data.zig");
const no_edits: test_data.NoEdits = .{};

test "builds every terrain tri, wound counter-clockwise from above" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const m = try build(testing.allocator, chunk, no_edits, .{});
    defer m.deinit(testing.allocator);
    try testing.expectEqual(3 * chunk.tris.len, m.vertexCount());
    for (0..m.vertexCount() / 3) |t| {
        const p = m.positions[t * 9 ..][0..9];
        const a: Vec3 = .{ .x = p[0], .y = p[1], .z = p[2] };
        const b: Vec3 = .{ .x = p[3], .y = p[4], .z = p[5] };
        const c: Vec3 = .{ .x = p[6], .y = p[7], .z = p[8] };
        try testing.expect(b.sub(a).cross(c.sub(a)).y >= 0);
    }
    try testing.expectEqual(0xFF, m.colors[3]);
}

test "faces are flat-shaded at their cell's height colour, in its biome" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const style: Style = .{};
    const m = try build(testing.allocator, chunk, no_edits, style);
    defer m.deinit(testing.allocator);
    const cell = chunk.cells[0];
    // A flat face: normal straight up, fully lit by the sun's vertical part.
    const i = 0; // cell 0's first vertex
    try testing.expectEqual(style.faceColor(cell.hex(), cell.height), std.mem.readInt(u32, m.colors[i * 4 ..][0..4], .big));
}

test "rims: lines only in gap quads, each vertex on one of the quad's rims" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const m = try build(testing.allocator, chunk, no_edits, .{});
    defer m.deinit(testing.allocator);
    var quads: usize = 0;
    for (chunk.cells, 0..) |cell, c| {
        const v = c * Chunk.tri_sequence * 3; // the cell's first vertex
        // Faces stay clean.
        for (m.rims[v * 2 ..][0 .. Chunk.face_tris * 6]) |r| try testing.expectEqual(no_rim, r);
        for (0..Chunk.quad_tris) |q| {
            const qv = v + (Chunk.face_tris + q) * 3;
            for (0..3) |k| {
                const r = m.rims[(qv + k) * 2 ..][0..2];
                // Every quad corner sits on one rim, across the gap from the
                // other, and on one bridge.
                try testing.expectApproxEqAbs(0, @min(r[0], r[1]), 1e-4);
                try testing.expect(@max(r[0], r[1]) > 0);
                const br = m.bridges[(qv + k) * 2 ..][0..2];
                try testing.expectApproxEqAbs(0, @min(br[0], br[1]), 1e-4);
            }
            quads += 1;
        }
        // The owning cell's rim is one of its sides: as long as its radius.
        const pair = chunk.cellTris(c)[Chunk.face_tris..][0..2].*;
        try testing.expectApproxEqAbs(cell.radius, quadEdges(pair)[0][1].sub(quadEdges(pair)[0][0]).length(), 1e-4);
    }
    try testing.expect(quads > 0);
    // Cell 0's last tri is a junction: no lines.
    try testing.expectEqual(no_rim, m.rims[(Chunk.tri_sequence - 1) * 3 * 2]);
}

test "seam mesh: each group's tris, lines in their quads, none in their junctions" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    var total: usize = 0;
    for (chunk.groups(), 0..) |key, g| {
        const m = try buildSeams(testing.allocator, &chunk, @as(Chunk.SeamMask, 1) << @intCast(g), no_edits, .{});
        defer m.deinit(testing.allocator);
        var want: usize = 0;
        for (chunk.seam_keys) |k| want += @intFromBool(k.eql(key));
        try testing.expectEqual(3 * want, m.vertexCount());
        total += want;
        // A corner group holds only junctions: no lines.
        if (key.also() != null) for (0..m.vertexCount()) |v| try testing.expectEqual(no_rim, m.rims[v * 2]);
    }
    try testing.expectEqual(chunk.seam_tris.len, total);

    const all = try buildSeams(testing.allocator, &chunk, ~@as(Chunk.SeamMask, 0), no_edits, .{});
    defer all.deinit(testing.allocator);
    try testing.expectEqual(3 * chunk.seam_tris.len, all.vertexCount());
    var quad_verts: usize = 0;
    for (0..all.vertexCount()) |v| {
        const r = all.rims[v * 2 ..][0..2];
        if (r[0] != no_rim) {
            try testing.expectApproxEqAbs(0, @min(r[0], r[1]), 1e-4);
            quad_verts += 1;
        }
    }
    var quad_tris: usize = 0;
    for (chunk.ring) |c| quad_tris += c.n_quad_tris;
    try testing.expectEqual(3 * quad_tris, quad_verts);
    const none = try buildSeams(testing.allocator, &chunk, 0, no_edits, .{});
    defer none.deinit(testing.allocator);
    try testing.expectEqual(0, none.vertexCount());
    try testing.expect(none.bounds().isEmpty());
}

test "bounds hold the chunk, from the ground to its highest cell" {
    const chunk = try Chunk.parse(test_data.chunk_bytes);
    const m = try build(testing.allocator, chunk, no_edits, .{});
    defer m.deinit(testing.allocator);
    const b = m.bounds();
    for (chunk.cells) |cell| {
        try testing.expect(cell.height >= b.min.y and cell.height <= b.max.y);
    }
    try testing.expect(b.max.x - b.min.x > 0 and b.max.z - b.min.z > 0);
}

test "partition lines stand out from every biome's darkest ground" {
    // The lowest ground colour, turned fully from the sun.
    const style: Style = .{};
    for (std.enums.values(Biomes.Biome)) |b| {
        const darkest = geom.color.shade(palette.ground(b, 0), style.ambient);
        try testing.expect(geom.color.luma(palette.line) * 1.5 < geom.color.luma(darkest));
    }
}

fn hasBorder(chunk: Chunk, biomes: Biomes) bool {
    const first = biomes.at(chunk.cells[0].hex());
    for (chunk.cells) |c| if (biomes.at(c.hex()) != first) return true;
    return false;
}

test "across a border every part has one biome, the one its props get; a dug cell keeps its own" {
    // Which part (`Part.of`) each tri of a cell's `tri_sequence` belongs to.
    const part_of = [Chunk.tri_sequence]u8{ 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 5 };
    var copy = test_data.chunk_bytes.*;
    const chunk = try Chunk.parse(&copy);
    const style: Style = for (0..1000) |seed| {
        const biomes: Biomes = .{ .seed = @intCast(seed) };
        if (hasBorder(chunk, biomes)) break .{ .biomes = biomes };
    } else return error.NoBorder;
    const dug: Hex = .{ .q = 1, .r = 1 };
    for ([_][]const Hex{ &.{}, &.{dug} }) |edited| {
        if (edited.len > 0) try setHeights(&chunk, edited, 0.123);
        const m = try build(testing.allocator, chunk, EditedCells{ .list = edited }, style);
        defer m.deinit(testing.allocator);
        for (chunk.cells, 0..) |cell, i| for (chunk.cellTris(i), part_of, 0..) |t, part, j| {
            const want = style.color(style.biomes.ofPart(cell.hex(), part), (t.a.y + t.b.y + t.c.y) / 3, upFacing(t).normal);
            const got = std.mem.readInt(u32, m.colors[(i * Chunk.tri_sequence + j) * 12 ..][0..4], .big);
            try testing.expectEqual(want >> 8, got >> 8); // the alpha is the aligned flag
        };
    }
}

const EditedCells = test_data.EditedCells;

/// Test-only height override: puts every vertex in `cells`, own and seam
/// tris alike, and those own cells' `height` at `h`. Checks first that no
/// other vertex is at `h`, so nothing else is level with them.
/// @param chunk {*const Chunk} parsed from a mutable copy of its bytes,
///   which its slices point into (so `@constCast` writes that copy).
fn setHeights(chunk: *const Chunk, cells: []const Hex, h: f32) !void {
    for ([_][]align(1) const Chunk.Tri{ chunk.tris, chunk.seam_tris }) |tris| {
        for (@constCast(tris)) |*t| for ([_]*align(1) Vec3{ &t.a, &t.b, &t.c }) |v| {
            if (Hex.indexOf(cells, cellAt(v.*)) != null) v.y = h else try testing.expect(v.y != h);
        };
    }
    for (@constCast(chunk.cells)) |*c| {
        if (Hex.indexOf(cells, c.hex()) != null) c.height = h;
    }
}

/// Builds `chunk`'s own mesh (`mask` null) or its seam mesh of `mask`, and
/// checks its aligned flag (the colours' alpha) tri by tri, for a chunk whose only level cells are
/// `level`: a tri is aligned when its corners lie in 2 or 3 of `level` and
/// none outside, one of them edited. Its 3 vertices agree.
/// @returns {usize} the number of aligned tris.
fn alignedCount(chunk: *const Chunk, mask: ?Chunk.SeamMask, level: []const Hex, edits: EditedCells) !usize {
    const m = if (mask) |k| try buildSeams(testing.allocator, chunk, k, edits, .{}) else try build(testing.allocator, chunk.*, edits, .{});
    defer m.deinit(testing.allocator);
    var n: usize = 0;
    for (0..m.vertexCount() / 3) |t| {
        const p = m.positions[t * 9 ..][0..9];
        var cells: [3]Hex = undefined;
        for (&cells, 0..) |*c, k| c.* = cellAt(.{ .x = p[k * 3], .y = p[k * 3 + 1], .z = p[k * 3 + 2] });
        const inside = for (cells) |c| {
            if (Hex.indexOf(level, c) == null) break false;
        } else true;
        const spans = !(cells[0].eql(cells[1]) and cells[1].eql(cells[2]));
        const dug = edits.edited(cells[0]) or edits.edited(cells[1]) or edits.edited(cells[2]);
        const want = inside and spans and dug;
        for (0..3) |k| try testing.expectEqual(if (want) aligned_alpha else plain_alpha, m.colors[(t * 3 + k) * 4 + 3]);
        n += @intFromBool(want);
    }
    return n;
}

/// The fixture's centre cell and its first neighbour, both own cells.
fn ownPair(chunk: *const Chunk) [2]Hex {
    const cell = chunk.cells[0].hex();
    return .{ cell, cell.neighbors()[0] };
}

fn heightOf(chunk: *const Chunk, cell: Hex) f32 {
    return chunk.cells[chunk.cellIndex(cell).?].height;
}

test "aligned: a cell dug level with one neighbour aligns their shared quad alone" {
    var copy = test_data.chunk_bytes.*;
    const chunk = try Chunk.parse(&copy);
    const pair = ownPair(&chunk);
    try setHeights(&chunk, &pair, heightOf(&chunk, pair[1]));
    try testing.expectEqual(2, try alignedCount(&chunk, null, &pair, .{ .list = pair[0..1] }));
}

test "aligned: a level pair across a chunk border, in the seam mesh that draws it" {
    var copy = test_data.chunk_bytes.*;
    const chunk = try Chunk.parse(&copy);
    var it = chunk.ringIterator();
    const item = while (it.next()) |item| {
        if (item.cell.n_quad_tris > 0) break item;
    } else unreachable;
    // A ring cell's quad: `d`–`a` along the ring cell (its owner), `b`–`c` along an own cell.
    const a, const b, _, _ = Chunk.quadCorners(item.tris[0..2].*);
    const pair = [2]Hex{ cellAt(a), cellAt(b) };
    try testing.expect(chunk.cellIndex(pair[0]) == null and chunk.cellIndex(pair[1]) != null);
    try setHeights(&chunk, &pair, heightOf(&chunk, pair[1]));
    // The neighbour chunk's cell is the dug one.
    const edits: EditedCells = .{ .list = pair[0..1] };
    const mask = @as(Chunk.SeamMask, 1) << @intCast(chunk.groupOf(item.keys[0]).?);
    try testing.expectEqual(2, try alignedCount(&chunk, mask, &pair, edits));
    // The neighbour owns the quad: none of the carrier's own tris is aligned.
    try testing.expectEqual(0, try alignedCount(&chunk, null, &pair, edits));
}

test "aligned: three cells level round a junction: it, and its quads that touch an edit" {
    var copy = test_data.chunk_bytes.*;
    const chunk = try Chunk.parse(&copy);
    const junction = chunk.cellTris(0)[Chunk.face_tris + Chunk.quad_tris];
    const cells = [3]Hex{ cellAt(junction.a), cellAt(junction.b), cellAt(junction.c) };
    for (cells) |c| try testing.expect(chunk.cellIndex(c) != null);
    try setHeights(&chunk, &cells, heightOf(&chunk, cells[0]));
    // Two dug: the junction and all 3 quads. One dug: the quad between the
    // other two has no edit.
    try testing.expectEqual(1 + 3 * 2, try alignedCount(&chunk, null, &cells, .{ .list = cells[0..2] }));
    try testing.expectEqual(1 + 2 * 2, try alignedCount(&chunk, null, &cells, .{ .list = cells[0..1] }));
}

test "aligned: never without an edit among the level cells" {
    var copy = test_data.chunk_bytes.*;
    const chunk = try Chunk.parse(&copy);
    const pair = ownPair(&chunk);
    try setHeights(&chunk, &pair, heightOf(&chunk, pair[1]));
    // Level as generated, and an edit elsewhere: no edit among them.
    const far = chunk.cells[chunk.cells.len - 1].hex();
    for ([_][]const Hex{ &.{}, &.{far} }) |list| {
        try testing.expectEqual(0, try alignedCount(&chunk, null, &pair, .{ .list = list }));
        try testing.expectEqual(0, try alignedCount(&chunk, ~@as(Chunk.SeamMask, 0), &pair, .{ .list = list }));
    }
    // Control: the same pair once one of them is dug.
    try testing.expectEqual(2, try alignedCount(&chunk, null, &pair, .{ .list = pair[0..1] }));
}

test "aligned: 0.0001 m apart is not level" {
    var copy = test_data.chunk_bytes.*;
    const chunk = try Chunk.parse(&copy);
    const pair = ownPair(&chunk);
    const h = heightOf(&chunk, pair[1]);
    const edits: EditedCells = .{ .list = pair[0..1] };
    try setHeights(&chunk, pair[0..1], h + 0.0001);
    try testing.expect(heightOf(&chunk, pair[0]) != h);
    try testing.expectEqual(0, try alignedCount(&chunk, null, pair[0..1], edits));
    // Control: exactly level.
    try setHeights(&chunk, &pair, h);
    try testing.expectEqual(2, try alignedCount(&chunk, null, &pair, edits));
}

test "toon: tops take the top tone at any sun bearing" {
    for ([_]f32{ 0, 90, 180, 270 }) |az| {
        const s: Style = .{ .toon = true, .sun = sky.direction(az, 30) };
        try testing.expectEqual(toon_top, s.light(Vec3.up));
        // 20° off level: still a top.
        try testing.expectEqual(toon_top, s.light(.{ .x = @sin(0.35), .y = @cos(0.35), .z = 0 }));
    }
}

test "toon: steep faces towards the sun are sides, away from it shadow" {
    const s: Style = .{ .toon = true };
    const towards = (Vec3{ .x = s.sun.x, .y = 0, .z = s.sun.z }).normalize();
    try testing.expectEqual(toon_side, s.light(towards));
    try testing.expectEqual(toon_shadow, s.light(towards.scale(-1)));
    try testing.expectEqual(toon_shadow, s.light(Vec3.up.scale(-1)));
    try testing.expectEqual(toon_side, s.cardLight(Vec3.up));
}

test "toon: the darkest tone keeps the partition lines readable" {
    try testing.expect(toon_shadow >= (Style{}).ambient);
}
