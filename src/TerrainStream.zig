//! Loads and frees terrain chunks around the player, as `core.streaming`
//! plans: generates each with gen-ffi's `ac_chunk` (Rust, linked into
//! both the native and the web build), parses it into `terrain`, uploads its
//! own mesh, and keeps per chunk one mesh of the seam tris `core.Chunk.SeamKey.drawn`
//! allows, which fill the gaps towards chunks that aren't loaded. The seam
//! meshes are rebuilt only when a chunk loads or unloads. What to draw is
//! the loaded chunks' `piece`, `trees`, `stones`, `shrooms` and `infants`
//! columns. Each chunk's props are its trees (`core.trees`, each grown for its
//! cell by `fl_tree` and kept in a `core.Forest`), its stones (`core.stones`)
//! then its shrooms (`core.shrooms`). They are spawned as entities under one
//! parent (`game.chunk`) a while after it loads (`tree_seeds_per_frame`, then
//! `prop_loads_per_frame`, nearest first: new chunks load far off, in the
//! fog), and are deleted with it; a dig keeps them, but for
//! the ones round the dug cell. Its decor (`core.props.isDecor`: pebbles and
//! infant shrooms) takes no entity: it is a list kept with the chunk, drawn
//! in the same meshes, and a dig clears it by the same rules. Its prop
//! meshes: stones and shrooms each at the far level, and at the near level while the eye is close; and its
//! infant shrooms while the eye is within `core.shroom_mesh.infant_distance`
//! (`core.PropMesh.wanted`).
//! The world has no edge within any walkable distance
//! (`core.Hex.toLowerRes` works in f32, which drifts thousands of km out).
const std = @import("std");
const rl = @import("raylib");
const ecs = @import("zflecs");
const core = @import("core");
const game = @import("game");
const terrain_render = @import("render/terrain.zig");
const props_render = @import("render/props.zig");
const TerrainStream = @This();

/// Most chunks loaded per frame, so a border crossing never hitches.
pub const loads_per_frame = core.streaming.crossingLoads(core.streaming.chunk_range);
/// Most chunks given their props per frame: placing, spawning and meshing
/// one chunk's stones and shrooms costs about as much as generating its terrain.
pub const prop_loads_per_frame = 1;
/// Most seeds tried per frame, each growing a tree; most fit at once, but
/// some cells take all their `core.trees.Pool.max_seeds`. Working out where a
/// chunk's trees stand takes about as long as a seed, and counts as one. A
/// chunk gets its props once all trees that reach over it are grown.
pub const tree_seeds_per_frame = 2;
/// Most seeds of young plants (`core.Sprouts`) tried per frame, about 0.1 ms each.
/// A chunk shows its undergrowth once all of it is grown.
pub const sprout_seeds_per_frame = 3;
/// Most chunks whose trees or undergrowth get their near mesh per frame: in
/// thick woods one takes up to half a frame. Those that wait show at the far
/// level, which looks the same where a near mesh is first needed.
pub const heavy_meshes_per_frame = 1;
/// What `update` may do in one call.
pub const Budget = struct {
    chunks: usize = loads_per_frame,
    props: usize = prop_loads_per_frame,
    tree_seeds: usize = tree_seeds_per_frame,
    sprout_seeds: usize = sprout_seeds_per_frame,
    heavy_meshes: usize = heavy_meshes_per_frame,

    /// Everything in range at once, for before the first frame.
    pub const all: Budget = .{ .chunks = std.math.maxInt(usize), .props = std.math.maxInt(usize), .tree_seeds = std.math.maxInt(usize), .sprout_seeds = std.math.maxInt(usize), .heavy_meshes = std.math.maxInt(usize) };
};

const Loaded = struct {
    coord: core.Hex,
    bytes: []u8,
    /// Views into `bytes`.
    chunk: core.Chunk,
    /// Its own mesh and one mesh of the seams in `seam_mask` (null while
    /// that is 0), with bounds round both.
    piece: terrain_render.Piece,
    /// Round its own mesh.
    bounds: core.Aabb,
    /// The seam groups in `piece.seams`.
    seam_mask: core.Chunk.SeamMask = 0,
    /// The parent of the chunk's tree, stone and shroom entities (`game.chunk`);
    /// null until they are spawned.
    props: ?ecs.entity_t = null,
    /// Its undergrowth, grown and still to grow; none until `props` is set.
    sprouts: core.Sprouts = .{},
    /// Its pebbles and infant shrooms, which have no entity; none until `props` is set.
    decor: core.props.Placed = .{},
    /// Its props' meshes, one piece per `Kind`.
    trees: props_render.Piece = .{},
    stones: props_render.Piece = .{},
    shrooms: props_render.Piece = .{},
    infants: props_render.Piece = .{},
    /// Empty until all its `sprouts` are grown.
    undergrowth: props_render.Piece = .{},
};

/// The kinds of prop a chunk draws, each its own `props_render.Piece`: the
/// infant shrooms apart from the rest, as they're drawn only near.
const Kind = enum {
    trees,
    stones,
    shrooms,
    infants,
    undergrowth,

    /// Whether flora grew it (`core.tree_mesh`): with needles, and near meshes
    /// so costly that they're built a few a frame.
    fn heavy(k: Kind) bool {
        return k == .trees or k == .undergrowth;
    }

    /// The loaded chunks' pieces of this kind.
    fn pieces(k: Kind, s: *TerrainStream) []props_render.Piece {
        return switch (k) {
            .trees => s.loaded.items(.trees),
            .stones => s.loaded.items(.stones),
            .shrooms => s.loaded.items(.shrooms),
            .infants => s.loaded.items(.infants),
            .undergrowth => s.loaded.items(.undergrowth),
        };
    }
};

/// `core.world`'s settings, with one world's seeds, as gen-ffi takes them (its `World`: keep the
/// fields in the same order).
const Settings = extern struct {
    chunk_radius: u32 = core.world.chunk_radius,
    hex_size: f32 = core.world.hex_size,
    max_height: f32 = core.world.max_height,
    plain_height: f32 = core.world.plain_height,
    height_seed: u32,
    radius_seed: u32,
    relief_seed: u32,
    relief_scale: f32 = core.world.relief_scale,
    relief_octaves: u32 = core.world.relief_octaves,

    fn of(seeds: core.world.Seeds) Settings {
        return .{ .height_seed = seeds.height, .radius_seed = seeds.radius, .relief_seed = seeds.relief };
    }
};

/// gen-ffi (`gen-ffi/src/apicult.rs`): HXCK bytes of chunk `q`, `r` with
/// `n_edits` stored edits of its own cells and entangled ring, freed with
/// `gen_free`; null (`out_len` 0, `out_err` an `AcError` code) if apicult
/// can't build it.
extern fn ac_chunk(world: *const Settings, q: i32, r: i32, edits: ?[*]const core.Edits.Edit, n_edits: usize, out_len: *usize, out_err: *u32) ?[*]u8;
/// The cells of chunk `q`, `r` and the 6 round it as generated
/// (`core.CellField`), freed with `gen_free`; null if one can't be built.
extern fn ac_cells_round(world: *const Settings, q: i32, r: i32, out_len: *usize) ?[*]u8;
/// One tree (gen-ffi's `flora.rs`; `core.TreeShape` reads it), freed with
/// `gen_free`; null if this seed gives none.
extern fn fl_tree(species: u32, seed: u32, pose: ?*const core.TreeShape.Pose, out_len: *usize) ?[*]u8;
/// Writes habit `index` of `species` to `out` (gen-ffi's `flora.rs`); false if
/// there is none.
extern fn fl_habit(species: u32, index: u32, out: *core.Habit) bool;
extern fn gen_free(ptr: [*]u8, len: usize) void;

/// Lists how flora grows each species under `tunables.species` in `world`.
pub fn showHabits(world: *ecs.world_t) void {
    for (std.enums.values(core.TreeShape.Species)) |species| {
        var habit: core.Habit = undefined;
        var i: u32 = 0;
        while (fl_habit(@backingInt(species), i, &habit)) : (i += 1) game.params.showHabit(world, species, i, habit);
    }
}

/// Grows `core.Forest`'s trees with flora.
const Grower = struct {
    pub fn grow(_: Grower, species: core.TreeShape.Species, seed: u32, pose: ?core.TreeShape.Pose) ?[]const u8 {
        var len: usize = 0;
        const ptr = fl_tree(@backingInt(species), seed, if (pose) |*p| p else null, &len) orelse return null;
        return ptr[0..len];
    }
    pub fn free(_: Grower, bytes: []const u8) void {
        gen_free(@constCast(bytes.ptr), bytes.len);
    }
};
const grower: Grower = .{};

gpa: std.mem.Allocator,
/// Holds the prop entities; must outlive the stream.
world: *ecs.world_t,
/// Which world it streams.
seeds: core.world.Seeds,
/// What all that is loaded was placed by; only `regrow` and `reset` change it.
params: core.Params,
terrain: core.Terrain,
/// The dug cells: every chunk is built from noise plus its edits.
edits: core.Edits,
/// The stones picked up, which don't come back when their chunk loads again.
picked: core.Picked = .empty,
/// The trees over the loaded chunks, grown and still to grow.
forest: core.Forest,
/// The loaded chunks' trees and shrooms the player walks round and digs can't
/// clear: a chunk has an entry exactly while its props are spawned.
blockers: core.Blockers,
/// The young plants standing, which slow the walker.
brush: core.Brush,
/// Scratch for one chunk's edits, reused by every `load`.
edit_buf: std.ArrayListUnmanaged(core.Edits.Edit) = .empty,
/// Scratch for the trees that reach over one chunk, with their shapes, its own first.
planted_buf: std.ArrayListUnmanaged(core.trees.Planted) = .empty,
/// Scratch for one chunk's trees, other props and grown young plants, reused.
tree_buf: std.ArrayListUnmanaged(core.Tree) = .empty,
placed: core.props.Placed = .{},
circle_buf: std.ArrayListUnmanaged(core.Brush.Circle) = .empty,
loaded: std.MultiArrayList(Loaded) = .empty,
/// Chunks that failed to load, so they aren't retried every frame.
broken: std.ArrayList(core.Hex) = .empty,
/// Set when the loaded set changed and a seam mesh is out of date.
stale: bool = false,
/// Whether the current run of failed refreshes was logged, so a lasting
/// shortage logs once, not every frame.
refresh_failure_logged: bool = false,
/// Likewise for near and infant meshes that failed to build.
near_failure_logged: bool = false,
/// Whether pines near the eye go up to their finest needles
/// (`core.tree_mesh.full_needles`); set by `setFullNeedles`.
full_needles: bool = false,
/// Banded toon light (`core.ChunkMesh.Style.toon`); set by `setToon`.
toon: bool = true,
material: terrain_render.Material,
prop_material: props_render.Material,

/// Call `deinit` before closing the window and before `world` ends.
/// `game.register` must have run on `world` before the first `update`.
/// @param number {u32} which world (`core.world.Seeds.of`); it is placed by
///   `core.Params`' defaults.
pub fn init(gpa: std.mem.Allocator, world: *ecs.world_t, number: u32) !TerrainStream {
    const seeds: core.world.Seeds = .of(number);
    const params: core.Params = .{};
    const material = try terrain_render.loadMaterial();
    errdefer material.unload();
    material.setInkLines(true); // as `toon` starts
    return .{
        .forest = .init(gpa, .of(seeds, &params)),
        .gpa = gpa,
        .world = world,
        .seeds = seeds,
        .params = params,
        .terrain = .init(gpa, core.world.chunk_radius, core.world.hex_size),
        .edits = .init(gpa, core.world.chunk_radius),
        .blockers = .init(gpa),
        .brush = .init(gpa),
        .material = material,
        .prop_material = try .load(),
    };
}

pub fn deinit(s: *TerrainStream) void {
    while (s.loaded.len > 0) s.unload(0);
    s.loaded.deinit(s.gpa);
    s.broken.deinit(s.gpa);
    s.terrain.deinit();
    s.edits.deinit();
    s.picked.deinit(s.gpa);
    s.blockers.deinit();
    s.brush.deinit();
    s.edit_buf.deinit(s.gpa);
    s.tree_buf.deinit(s.gpa);
    s.planted_buf.deinit(s.gpa);
    s.forest.deinit();
    s.placed.deinit(s.gpa);
    s.circle_buf.deinit(s.gpa);
    s.material.unload();
    s.prop_material.unload();
}

/// Drops everything loaded, every dig and what was picked up, and turns to world `number`,
/// placed by `params`: the next `update` starts loading it. Call it between ECS steps.
pub fn reset(s: *TerrainStream, number: u32, params: core.Params) void {
    s.edits.clear();
    s.picked.clear();
    s.seeds = .of(number);
    s.regrow(params);
}

/// Drops everything loaded, so that the next `update` starts loading it again,
/// placed by `params`. What was dug stays dug, and what was picked up stays gone.
/// Call it between ECS steps.
pub fn regrow(s: *TerrainStream, params: core.Params) void {
    while (s.loaded.len > 0) s.unload(0);
    s.broken.clearRetainingCapacity();
    s.forest.keepOnly(&.{});
    s.params = params;
    s.forest.settings = .of(s.seeds, &s.params);
}

/// How this world's terrain is coloured and lit, and what lies on it; dig
/// bursts take their colour from it too.
pub fn style(s: *const TerrainStream) core.ChunkMesh.Style {
    return .{ .biomes = s.biomes(), .toon = s.toon };
}

/// Which biome lies where in this world.
pub fn biomes(s: *const TerrainStream) core.Biomes {
    return .{ .seed = s.seeds.biome };
}

/// Within `budget`: loads the missing chunks round world point `x`, `z` and frees
/// those out of range; grows the trees of the loaded chunks and gives them their
/// props, nearest first; and builds or frees near and infant meshes for an
/// eye there; after any change, rebuilds the seam meshes that changed.
pub fn update(s: *TerrainStream, x: f32, z: f32, budget: Budget) void {
    var load_buf: [core.Hex.rangeCount(core.streaming.chunk_range.load)]core.Hex = undefined;
    var unload_buf: [core.Hex.rangeCount(core.streaming.chunk_range.keep)]core.Hex = undefined;
    const plan = core.streaming.plan(core.streaming.chunk_range, s.terrain.chunkAt(x, z), World{ .s = s }, s.loaded.items(.coord), budget.chunks, &load_buf, unload_buf[0..s.loaded.len]);
    for (plan.unload) |c| {
        s.unload(core.Hex.indexOf(s.loaded.items(.coord), c).?);
    }
    for (plan.load) |c| s.loadOrMarkBroken(c);
    if (s.stale) s.forest.keepOnly(s.loaded.items(.coord));
    for (0..budget.tree_seeds) |_| {
        const i = s.nearestWithoutProps(x, z, .growing) orelse break;
        s.growTree(s.loaded.items(.coord)[i]) catch {
            std.log.err("out of memory: trees are behind; retrying next frame", .{});
            break;
        };
    }
    for (0..budget.props) |_| {
        const i = s.nearestWithoutProps(x, z, .grown) orelse break;
        s.addProps(i) catch {
            std.log.err("out of memory: chunk {d},{d} has no stones or shrooms yet; retrying next frame", .{ s.loaded.items(.coord)[i].q, s.loaded.items(.coord)[i].r });
            break;
        };
    }
    for (0..budget.sprout_seeds) |_| {
        const i = s.nearestSprouting(x, z) orelse break;
        s.growSprout(i) catch {
            std.log.err("out of memory: the undergrowth is behind; retrying next frame", .{});
            break;
        };
    }
    s.updateCloseMeshes(x, z, budget.heavy_meshes);
    if (!s.stale) return;
    if (s.refresh()) {
        s.refresh_failure_logged = false;
    } else |_| if (!s.refresh_failure_logged) {
        std.log.err("out of memory: some terrain seams are behind; retrying each frame", .{});
        s.refresh_failure_logged = true;
    }
}

/// Rebuilds each chunk's seam mesh whose drawn seams changed. A chunk
/// whose seam mesh fails to build draws no seams until a retry works: its
/// old mesh may hold seams a loaded owner now draws itself, and drawing
/// both would z-fight. `stale` then stays set, so the next `update` retries.
fn refresh(s: *TerrainStream) error{OutOfMemory}!void {
    var complete = true;
    const set: core.Chunk.LoadedSet = .{ .coords = s.loaded.items(.coord) };
    for (s.loaded.items(.chunk), s.loaded.items(.seam_mask), s.loaded.items(.piece), s.loaded.items(.bounds)) |chunk, *mask, *piece, own| {
        const want = chunk.drawnSeams(set);
        if (want == mask.*) continue;
        if (piece.seams) |old| rl.unloadMesh(old);
        mask.* = 0;
        piece.seams = null;
        piece.bounds = own;
        if (want == 0) continue;
        const cpu = core.ChunkMesh.buildSeams(s.gpa, &chunk, want, &s.edits, s.style()) catch {
            complete = false;
            continue;
        };
        defer cpu.deinit(s.gpa);
        mask.* = want;
        piece.seams = terrain_render.upload(cpu);
        piece.bounds = own.join(cpu.bounds());
    }
    if (!complete) return error.OutOfMemory;
    s.stale = false;
}

/// The loaded chunks' pieces of every kind of prop but the stones, which
/// alone carry the dig arrows.
pub fn plainPieces(s: *TerrainStream) [n_kinds - 1][]const props_render.Piece {
    var out: [n_kinds - 1][]const props_render.Piece = undefined;
    var n: usize = 0;
    for (std.enums.values(Kind)) |kind| if (kind != .stones) {
        out[n] = kind.pieces(s);
        n += 1;
    };
    return out;
}
const n_kinds = std.enums.values(Kind).len;

/// The level of the trees' near meshes.
fn nearTrees(s: *const TerrainStream) core.tree_mesh.Lod {
    return if (s.full_needles) .near_full else .near;
}

/// Sets `full_needles`. The next `update`s rebuild the trees' and the
/// undergrowth's near meshes, `heavy_meshes_per_frame` at a time.
pub fn setFullNeedles(s: *TerrainStream, on: bool) void {
    s.full_needles = on;
    s.prop_material.setNeedles(s.nearTrees());
    for (std.enums.values(Kind)) |kind| if (kind.heavy()) for (kind.pieces(s)) |*p| if (p.near) |m| {
        rl.unloadMesh(m);
        p.near = null;
    };
}

/// Sets `toon`. The light is baked into the meshes, so every loaded chunk
/// is dropped and the next `update` builds it again, the same props as
/// before. The grown trees stay: the light isn't in their shapes.
pub fn setToon(s: *TerrainStream, on: bool) void {
    s.toon = on;
    s.material.setInkLines(on);
    while (s.loaded.len > 0) s.unload(0);
}

/// Builds each chunk's near meshes while an eye at `x`, `z` is within the
/// piece's `near_to`, and frees those it has moved away from. Of the `heavy`
/// kinds' it builds at most `max_heavy`, nearest first. A chunk whose
/// near mesh can't be built shows those props at the far level (or, for
/// infants, not at all), and tries again next frame; the first of a run of
/// failing frames is logged.
fn updateCloseMeshes(s: *TerrainStream, x: f32, z: f32, max_heavy: usize) void {
    var failed = false;
    defer {
        if (failed and !s.near_failure_logged) std.log.err("out of memory: some near props show at the far level; retrying each frame", .{});
        s.near_failure_logged = failed;
    }
    for (std.enums.values(Kind)) |kind| {
        for (kind.pieces(s), 0..) |*p, i| {
            if (!s.nearIsWrong(i, p.*, x, z)) continue;
            if (p.near) |m| {
                rl.unloadMesh(m);
                p.near = null;
            } else if (!kind.heavy()) s.buildNear(i, kind) catch {
                failed = true;
            };
        }
    }
    for (0..max_heavy) |_| {
        const i, const kind = s.nearestWithoutHeavy(x, z) orelse break;
        s.buildNear(i, kind) catch {
            failed = true;
            break;
        };
    }
}

/// Whether `p`, a piece of loaded chunk `i`, lacks a near mesh that an eye at
/// `x`, `z` needs, or has one it no longer does.
fn nearIsWrong(s: *const TerrainStream, i: usize, p: props_render.Piece, x: f32, z: f32) bool {
    if (s.loaded.items(.props)[i] == null or p.bounds.isEmpty()) return false;
    const near_to = p.near_to orelse return false;
    return core.PropMesh.wanted(p.bounds, x, z, near_to, p.near != null) != (p.near != null);
}

/// The nearest of what it is offered.
fn Nearest(comptime T: type) type {
    return struct {
        best: ?T = null,
        d: f32 = std.math.inf(f32),

        fn offer(n: *@This(), what: T, d: f32) void {
            if (d < n.d) n.* = .{ .best = what, .d = d };
        }
    };
}

/// The loaded chunk nearest `x`, `z` that lacks a near mesh it needs of a
/// `heavy` kind, and that kind.
fn nearestWithoutHeavy(s: *TerrainStream, x: f32, z: f32) ?Heavy {
    var nearest: Nearest(Heavy) = .{};
    for (std.enums.values(Kind)) |kind| {
        if (!kind.heavy()) continue;
        for (kind.pieces(s), 0..) |p, i| {
            if (p.near != null or !s.nearIsWrong(i, p, x, z)) continue;
            nearest.offer(.{ i, kind }, p.bounds.distanceXz(x, z));
        }
    }
    return nearest.best;
}

const Heavy = struct { usize, Kind };

/// The loaded chunk nearest `x`, `z` whose undergrowth isn't all grown.
fn nearestSprouting(s: *const TerrainStream, x: f32, z: f32) ?usize {
    var nearest: Nearest(usize) = .{};
    for (s.loaded.items(.sprouts), s.loaded.items(.undergrowth), s.loaded.items(.bounds), 0..) |*sprouts, piece, bounds, i| {
        if (sprouts.plants.items.len == 0 or (sprouts.ready() and piece.far != null)) continue;
        nearest.offer(i, bounds.distanceXz(x, z));
    }
    return nearest.best;
}

/// Tries one seed for loaded chunk `i`'s undergrowth; once all of it is grown,
/// builds its far mesh.
fn growSprout(s: *TerrainStream, i: usize) error{OutOfMemory}!void {
    const sprouts = &s.loaded.items(.sprouts)[i];
    sprouts.growNext(grower) catch |err| switch (err) {
        error.BadTree => std.log.err("a young plant is garbled: gen-ffi and core.TreeShape disagree", .{}),
    };
    if (sprouts.ready()) try s.undergrowthMesh(i);
}

/// Builds the far mesh of loaded chunk `i`'s undergrowth, all grown, which slows
/// the walker from now on. Its near mesh comes from `updateCloseMeshes`.
fn undergrowthMesh(s: *TerrainStream, i: usize) error{OutOfMemory}!void {
    const sprouts = &s.loaded.items(.sprouts)[i];
    const piece = try s.farTrees(sprouts.grown.items, core.undergrowth.near_distance);
    errdefer piece.unload();
    try s.setBrush(i);
    s.loaded.items(.undergrowth)[i] = piece;
}

/// Lets what is grown of loaded chunk `i`'s undergrowth, and the low branches of
/// its trees, slow the walker.
fn setBrush(s: *TerrainStream, i: usize) error{OutOfMemory}!void {
    s.circle_buf.clearRetainingCapacity();
    try core.trees.wadeCircles(s.loaded.items(.sprouts)[i].grown.items, s.gpa, &s.circle_buf);
    try core.trees.wadeCircles(try s.ownTrees(i), s.gpa, &s.circle_buf);
    try s.brush.set(s.loaded.items(.coord)[i], s.circle_buf.items);
}

/// The trees on loaded chunk `i` itself, all grown, with their shapes.
/// @returns {[]const core.trees.Planted} in `planted_buf`, until its next use.
fn ownTrees(s: *TerrainStream, i: usize) error{OutOfMemory}![]const core.trees.Planted {
    s.planted_buf.clearRetainingCapacity();
    const own = try s.forest.over(s.loaded.items(.coord)[i], s.gpa, &s.planted_buf);
    return s.planted_buf.items[0..own];
}

/// The piece of `planted`, trees or young plants, with its far mesh.
/// @param near_to {f32} how far from the eye their near mesh shows, m.
fn farTrees(s: *const TerrainStream, planted: []const core.trees.Planted, near_to: f32) error{OutOfMemory}!props_render.Piece {
    const mesh = try core.tree_mesh.build(s.gpa, planted, .far, s.style());
    defer mesh.deinit(s.gpa);
    return .{ .bounds = core.tree_mesh.bounds(planted, mesh), .far = props_render.upload(mesh), .near_to = near_to };
}

/// Builds the near mesh of loaded chunk `i`'s props of `kind`, which are spawned.
fn buildNear(s: *TerrainStream, i: usize, kind: Kind) error{OutOfMemory}!void {
    const cpu = try s.nearMesh(i, kind);
    defer cpu.deinit(s.gpa);
    kind.pieces(s)[i].near = props_render.upload(cpu);
}

/// The loaded chunk nearest world point `x`, `z` whose props aren't spawned
/// yet, of those whose trees are still growing or all grown.
fn nearestWithoutProps(s: *const TerrainStream, x: f32, z: f32, trees: enum { growing, grown }) ?usize {
    var nearest: Nearest(usize) = .{};
    for (s.loaded.items(.props), s.loaded.items(.coord), s.loaded.items(.bounds), 0..) |parent, coord, bounds, i| {
        if (parent != null or s.forest.ready(coord) != (trees == .grown)) continue;
        nearest.offer(i, bounds.distanceXz(x, z));
    }
    return nearest.best;
}

/// Places loaded chunk `i`'s trees, all grown, then its stones and its shrooms
/// (which may take stones' places) clear of them and of the parts round a dug
/// cell, spawns them and builds their far meshes. Its undergrowth is placed too,
/// and grows from the next `growSprout` on.
fn addProps(s: *TerrainStream, i: usize) error{OutOfMemory}!void {
    const chunk = s.loaded.items(.chunk)[i];
    s.planted_buf.clearRetainingCapacity();
    const own = try s.forest.over(chunk.coord, s.gpa, &s.planted_buf);
    // With the trees round the chunk, whose crowns may reach over it.
    try core.props.forChunk(s.seeds, &s.params, chunk, &s.edits, &s.picked, .{ .trees = s.planted_buf.items }, s.gpa, &s.placed);
    var decor: core.props.Placed = .{};
    errdefer decor.deinit(s.gpa);
    try core.props.splitDecor(&s.params.stones, &s.placed, s.gpa, &decor);
    var sprouts: core.Sprouts = try .init(s.gpa, s.placed.plants.items);
    errdefer sprouts.deinit(s.gpa, grower);
    s.tree_buf.clearRetainingCapacity();
    for (s.planted_buf.items[0..own]) |p| try s.tree_buf.append(s.gpa, p.tree);
    try s.blockers.set(chunk.coord, s.tree_buf.items, s.placed.shrooms.items);
    errdefer s.blockers.remove(chunk.coord);
    // Its trees' low branches slow the walker already; no undergrowth is grown yet.
    // This lists the same trees in `planted_buf` again.
    try s.setBrush(i);
    errdefer s.brush.remove(chunk.coord);
    const parent = game.chunk.spawn(s.world, chunk.coord);
    errdefer game.chunk.despawn(s.world, parent);
    game.chunk.spawnAll(s.world, parent, core.Tree, s.tree_buf.items);
    game.chunk.spawnAll(s.world, parent, core.Stone, s.placed.stones.items);
    game.chunk.spawnAll(s.world, parent, core.Shroom, s.placed.shrooms.items);
    // The props just spawned are still in the buffers.
    const trees = try s.farTrees(s.planted_buf.items[0..own], core.tree_mesh.near_distance);
    errdefer trees.unload();
    try s.withDecor(&decor);
    try s.farMeshes(i);
    // Nothing may fail from here on: the chunk holds the meshes.
    s.loaded.items(.trees)[i] = trees;
    s.loaded.items(.sprouts)[i] = sprouts;
    s.loaded.items(.decor)[i] = decor;
    s.loaded.items(.props)[i] = parent;
}

/// Brings the trees over chunk `coord` one step on: lists them, or tries a
/// seed for one.
fn growTree(s: *TerrainStream, coord: core.Hex) error{OutOfMemory}!void {
    if (!s.forest.has(coord)) return s.forest.add(coord, s.fieldRound(coord));
    s.forest.growNext(coord, grower) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.BadTree => std.log.err("a tree over chunk {d},{d} is garbled: gen-ffi and core.TreeShape disagree", .{ coord.q, coord.r }),
    };
}

/// The cells round chunk `coord` as generated. None, logged, if apicult can't
/// build a chunk round it: it then gets no trees.
fn fieldRound(s: *const TerrainStream, coord: core.Hex) core.CellField {
    const none = core.CellField.init(coord, &.{}) catch unreachable;
    var len: usize = 0;
    const ptr = ac_cells_round(&.of(s.seeds), coord.q, coord.r, &len) orelse {
        std.log.err("apicult can't build the chunks round {d},{d}: it has no trees", .{ coord.q, coord.r });
        return none;
    };
    defer gen_free(ptr, len);
    return core.CellField.init(coord, ptr[0..len]) catch {
        std.log.err("apicult's cells round chunk {d},{d} are garbled: it has no trees", .{ coord.q, coord.r });
        return none;
    };
}

/// Builds loaded chunk `i`'s far meshes from the props in
/// `placed`, and sets every piece's bounds. Its near meshes, and the
/// infants' (they have no far one), come from `updateCloseMeshes`.
fn farMeshes(s: *TerrainStream, i: usize) error{OutOfMemory}!void {
    const shrooms = try core.shroom_mesh.build(s.gpa, s.placed.shrooms.items, .far, s.style());
    defer shrooms.deinit(s.gpa);
    s.loaded.items(.stones)[i] = try s.farStones();
    s.loaded.items(.shrooms)[i] = .{ .bounds = core.shroom_mesh.bounds(s.placed.shrooms.items, .far), .far = props_render.upload(shrooms) };
    s.loaded.items(.infants)[i] = .{ .bounds = core.shroom_mesh.bounds(s.placed.shrooms.items, .infants), .near_to = core.shroom_mesh.infant_distance };
}

/// The piece of the stones in `placed`, with its far mesh.
fn farStones(s: *const TerrainStream) error{OutOfMemory}!props_render.Piece {
    const mesh = try core.stone_mesh.build(s.gpa, s.placed.stones.items, .far, s.style(), s.params.stones.decor_reach);
    defer mesh.deinit(s.gpa);
    return .{ .bounds = mesh.bounds(), .far = props_render.upload(mesh) };
}

/// Appends `decor`'s stones and shrooms to `placed`, after the chunk's
/// entities, so its meshes hold both.
fn withDecor(s: *TerrainStream, decor: *const core.props.Placed) error{OutOfMemory}!void {
    try s.placed.stones.appendSlice(s.gpa, decor.stones.items);
    try s.placed.shrooms.appendSlice(s.gpa, decor.shrooms.items);
}

/// What a chunk keeps of its props over a dig's reload: the parent of their
/// entities, the trees' mesh, as no dig changes a tree, its undergrowth with
/// its mesh, and its decor.
const Kept = struct {
    parent: ?ecs.entity_t,
    trees: props_render.Piece,
    sprouts: core.Sprouts,
    undergrowth: props_render.Piece,
    decor: core.props.Placed,

    /// Gives them up.
    fn drop(k: Kept, gpa: std.mem.Allocator, world: *ecs.world_t) void {
        k.trees.unload();
        k.undergrowth.unload();
        var sprouts = k.sprouts;
        sprouts.deinit(gpa, grower);
        var decor = k.decor;
        decor.deinit(gpa);
        if (k.parent) |p| game.chunk.despawn(world, p);
    }
};

/// Takes chunk `i`'s props out of it and frees their other meshes.
/// @returns {Kept} the caller's, to give back (`keepProps`) or `drop`.
fn takeProps(s: *TerrainStream, i: usize) Kept {
    const kept: Kept = .{ .parent = s.loaded.items(.props)[i], .trees = s.loaded.items(.trees)[i], .sprouts = s.loaded.items(.sprouts)[i], .undergrowth = s.loaded.items(.undergrowth)[i], .decor = s.loaded.items(.decor)[i] };
    s.loaded.items(.props)[i] = null;
    s.loaded.items(.trees)[i] = .{};
    s.loaded.items(.sprouts)[i] = .{};
    s.loaded.items(.undergrowth)[i] = .{};
    s.loaded.items(.decor)[i] = .{};
    s.blockers.remove(s.loaded.items(.coord)[i]);
    s.brush.remove(s.loaded.items(.coord)[i]);
    for (std.enums.values(Kind)) |kind| {
        const p = &kind.pieces(s)[i];
        p.unload();
        p.* = .{};
    }
    return kept;
}

/// After a dig of `cell`, gives reloaded chunk `i` back its prop entities,
/// undergrowth and decor, but for what stands on parts touching `cell`, and
/// rebuilds its far meshes from them; `update` that of an undergrowth that
/// lost a plant.
/// @param kept {Kept} with a `parent`.
fn keepProps(s: *TerrainStream, i: usize, kept: Kept, cell: core.Hex) error{OutOfMemory}!void {
    const parent = kept.parent.?;
    s.loaded.items(.props)[i] = parent;
    s.loaded.items(.trees)[i] = kept.trees;
    s.loaded.items(.sprouts)[i] = kept.sprouts;
    const decor = &s.loaded.items(.decor)[i];
    decor.* = kept.decor;
    const piece = &s.loaded.items(.undergrowth)[i];
    piece.* = kept.undergrowth;
    const sprouts = &s.loaded.items(.sprouts)[i];
    if (sprouts.clear(&s.terrain, cell, grower)) {
        piece.unload();
        piece.* = .{};
    }
    try s.setBrush(i);
    const cleared: Cleared = .{ .terrain = &s.terrain, .cell = cell };
    try game.chunk.despawnWhere(s.world, parent, core.Stone, s.gpa, cleared);
    try game.chunk.despawnWhere(s.world, parent, core.Shroom, s.gpa, cleared);
    inline for (.{ &decor.stones, &decor.shrooms }) |list| {
        var n: usize = 0;
        for (list.items) |p| if (!cleared.picks(p)) {
            list.items[n] = p;
            n += 1;
        };
        list.items.len = n;
    }
    try s.collect(parent, core.Tree, &s.tree_buf);
    try s.collect(parent, core.Stone, &s.placed.stones);
    try s.collect(parent, core.Shroom, &s.placed.shrooms);
    try s.blockers.set(s.loaded.items(.coord)[i], s.tree_buf.items, s.placed.shrooms.items);
    try s.withDecor(decor);
    try s.farMeshes(i);
}

/// The props a dig of `cell` clears (`core.stones.clearedBy`,
/// `core.shrooms.clearedBy`).
const Cleared = struct {
    terrain: *const core.Terrain,
    cell: core.Hex,

    pub fn picks(c: Cleared, prop: anytype) bool {
        return switch (@TypeOf(prop)) {
            core.Stone => core.stones.clearedBy(c.terrain, c.cell, prop),
            core.Shroom => core.shrooms.clearedBy(c.terrain, c.cell, prop),
            else => @compileError("not a prop"),
        };
    }
};

/// Fills `buf` with the `T`s under `parent`.
fn collect(s: *TerrainStream, parent: ecs.entity_t, comptime T: type, buf: *std.ArrayListUnmanaged(T)) error{OutOfMemory}!void {
    buf.clearRetainingCapacity();
    try game.chunk.collect(s.world, parent, T, s.gpa, buf);
}

/// The near mesh of the props of `kind` of loaded chunk `i`: the trees from the
/// forest and the undergrowth from its `sprouts`, which have their shapes, the
/// rest from their entities under `parent` (only that kind's) and its decor.
fn nearMesh(s: *TerrainStream, i: usize, kind: Kind) error{OutOfMemory}!core.PropMesh {
    const parent = s.loaded.items(.props)[i].?;
    switch (kind) {
        .trees => return core.tree_mesh.build(s.gpa, try s.ownTrees(i), s.nearTrees(), s.style()),
        .undergrowth => return core.tree_mesh.build(s.gpa, s.loaded.items(.sprouts)[i].grown.items, s.nearTrees(), s.style()),
        .stones => {
            try s.collect(parent, core.Stone, &s.placed.stones);
            try s.withDecor(&s.loaded.items(.decor)[i]);
            return core.stone_mesh.build(s.gpa, s.placed.stones.items, .near, s.style(), s.params.stones.decor_reach);
        },
        // Shroom entities are obstacles only, the infants all decor.
        .shrooms => {
            try s.collect(parent, core.Shroom, &s.placed.shrooms);
            return core.shroom_mesh.build(s.gpa, s.placed.shrooms.items, .near, s.style());
        },
        .infants => return core.shroom_mesh.build(s.gpa, s.loaded.items(.decor)[i].shrooms.items, .infants, s.style()),
    }
}

/// What `core.streaming.plan` may load: any chunk that hasn't failed.
const World = struct {
    s: *const TerrainStream,
    pub fn has(w: World, c: core.Hex) bool {
        return core.Hex.indexOf(w.s.broken.items, c) == null;
    }
};

/// Loads `coord`, or logs why not and lists it in `broken`.
fn loadOrMarkBroken(s: *TerrainStream, coord: core.Hex) void {
    s.load(coord) catch |err| {
        std.log.err("terrain chunk {d},{d}: {t}", .{ coord.q, coord.r, err });
        s.broken.append(s.gpa, coord) catch std.log.err("out of memory: chunk {d},{d} will be retried", .{ coord.q, coord.r });
    };
}

fn load(s: *TerrainStream, coord: core.Hex) !void {
    s.edit_buf.clearRetainingCapacity();
    try s.edits.forChunk(coord, &s.edit_buf, s.gpa);
    var len: usize = 0;
    var err: u32 = 0;
    const edits = s.edit_buf.items;
    const ptr = ac_chunk(&.of(s.seeds), coord.q, coord.r, edits.ptr, edits.len, &len, &err) orelse {
        std.log.err("apicult can't build chunk {d},{d}: error {d} (gen-ffi's AcError)", .{ coord.q, coord.r, err });
        return error.GeneratorFailed;
    };
    const bytes = ptr[0..len];
    errdefer gen_free(bytes.ptr, bytes.len);
    const chunk = try core.Chunk.parse(bytes);
    if (!chunk.coord.eql(coord)) return error.WrongChunk;

    const cpu = try core.ChunkMesh.build(s.gpa, chunk, &s.edits, s.style());
    defer cpu.deinit(s.gpa);
    try s.loaded.ensureUnusedCapacity(s.gpa, 1);
    try s.terrain.insert(chunk);
    // Its seam mesh comes from the next `refresh`, its props from `update`.
    s.loaded.appendAssumeCapacity(.{ .coord = coord, .bytes = bytes, .chunk = chunk, .piece = .{ .bounds = cpu.bounds(), .own = terrain_render.upload(cpu), .seams = null }, .bounds = cpu.bounds() });
    s.stale = true;
}

/// What an aim ray meets first within its reach.
pub const Target = union(enum) {
    /// No prop, and no ground or only a gap or junction; or a tree. A ray
    /// passes the undergrowth.
    nothing,
    /// A stone or shroom with an entity: no decor.
    prop: ecs.entity_t,
    /// The flat top of this cell.
    cell: core.Hex,
};

/// What a ray meets first: a prop hides the ground behind it.
/// @param origin {core.Vec3} where the ray starts.
/// @param dir {core.Vec3} its direction, unit length.
/// @param max_dist {f32} how far to look, m.
pub fn targetAlong(s: *const TerrainStream, origin: core.Vec3, dir: core.Vec3, max_dist: f32) Target {
    const ground = s.terrain.raycast(origin, dir, max_dist);
    var within = if (ground) |p| p.sub(origin).length() else max_dist;
    var first: ?Target = null;
    for (s.loaded.items(.props), s.loaded.items(.trees), s.loaded.items(.stones), s.loaded.items(.shrooms), s.loaded.items(.infants)) |props, trees, stones, shrooms, infants| {
        const parent = props orelse continue;
        // An overhanging stone or a cap may reach past its chunk: the props' own bounds.
        const box = trees.bounds.join(stones.bounds).join(shrooms.bounds).join(infants.bounds);
        if (box.isEmpty() or box.distanceXz(origin.x, origin.z) > within) continue;
        inline for (.{ core.Tree, core.Stone, core.Shroom }) |T| {
            if (game.chunk.nearestAlong(s.world, parent, T, origin, dir, within)) |hit| {
                within = hit.distance;
                // Trees take no focus.
                first = if (T == core.Tree) .nothing else .{ .prop = hit.entity };
            }
        }
    }
    if (first) |t| return t;
    const at = ground orelse return .nothing;
    return if (s.terrain.faceAt(at.x, at.z)) |c| .{ .cell = c } else .nothing;
}

/// What a dig of `cell` would do (`core.dig.verdictAt`, over `blockers`).
pub fn canDig(s: *const TerrainStream, cell: core.Hex) core.dig.Verdict {
    var buf: [3]core.Hex = undefined;
    return core.dig.verdictAt(&s.terrain, cell, &s.blockers, s.edits.chunksHolding(cell, &buf));
}

/// Digs `cell` to the height `canDig` gives and rebuilds every loaded chunk
/// whose layout holds it, 1 to 3 (apicult's consumer rule 3), each from
/// noise plus its edits; their stones and shrooms stay, but for those on the
/// parts round the dug cell. Call it between ECS steps, never during one
/// (systems read the terrain), and before `update`, whose refresh rebuilds
/// the seams for the reloaded chunks.
/// @param cell {core.Hex} the cell to dig.
/// @returns {?[6]core.Vec3} the cell's face rim before the dig, or null if
///   nothing was dug (`canDig` isn't `can_dig`).
pub fn dig(s: *TerrainStream, cell: core.Hex) error{OutOfMemory}!?[6]core.Vec3 {
    const to = switch (s.canDig(cell)) {
        .can_dig => |d| d.height,
        else => return null,
    };
    const rim = s.terrain.faceRim(cell).?;
    try s.edits.dig(cell, rim[0].y, to);
    var buf: [3]core.Hex = undefined;
    for (s.edits.chunksHolding(cell, &buf)) |c| {
        const i = core.Hex.indexOf(s.loaded.items(.coord), c) orelse continue;
        // Its props outlive the reload: placement is seeded per part and
        // reads the heights as generated, so only those on parts round the
        // dug cell change, and they go.
        const kept = s.takeProps(i);
        s.unload(i);
        // Not `broken` on a failure: it loaded before, so leave it to
        // `update`, which retries it (nearest first) and marks it broken
        // only if that fails too.
        s.load(c) catch |err| {
            std.log.err("terrain chunk {d},{d}: {t}; reloading after the dig", .{ c.q, c.r, err });
            kept.drop(s.gpa, s.world);
            continue;
        };
        if (kept.parent == null) continue; // not spawned yet: `update` will
        s.keepProps(s.loaded.len - 1, kept, cell) catch {
            // Start over within `update`'s budget.
            std.log.err("out of memory: chunk {d},{d}'s stones and shrooms will be placed again", .{ c.q, c.r });
            s.takeProps(s.loaded.len - 1).drop(s.gpa, s.world);
        };
    }
    return rim;
}

/// Whether `target` is a stone, which `pickUp` takes.
pub fn canPickUp(s: *const TerrainStream, target: Target) bool {
    return target == .prop and ecs.has_id(s.world, target.prop, ecs.id(core.Stone));
}

/// Takes the stone `prop` out of the world for good and rebuilds its chunk's
/// far stone mesh. Call it between ECS steps, and before `update`, which
/// builds the near one again.
/// @param prop {ecs.entity_t} what the aim ray meets (`Target.prop`).
/// @returns {?core.Stone} the stone, or null if `prop` isn't one.
pub fn pickUp(s: *TerrainStream, prop: ecs.entity_t) error{OutOfMemory}!?core.Stone {
    const stone = (ecs.get(s.world, prop, core.Stone) orelse return null).*;
    const i = core.Hex.indexOf(s.loaded.items(.coord), stone.cell.toLowerRes(core.world.chunk_radius)).?;
    // The mesh first, as it may fail: the stone then stays as it is.
    const stones = &s.placed.stones;
    try s.collect(s.loaded.items(.props)[i].?, core.Stone, stones);
    for (stones.items, 0..) |x, n| if (std.meta.eql(x, stone)) {
        _ = stones.swapRemove(n);
        break;
    };
    try s.withDecor(&s.loaded.items(.decor)[i]);
    const new = try s.farStones();
    errdefer new.unload();
    try s.picked.add(s.gpa, stone);
    ecs.delete(s.world, prop);
    const piece = &s.loaded.items(.stones)[i];
    piece.unload();
    piece.* = new;
    return stone;
}

/// Frees chunk `i`. Its trees stay in the forest until `update`, as a dig
/// loads it again at once.
fn unload(s: *TerrainStream, i: usize) void {
    const l = s.loaded.get(i);
    s.terrain.remove(l.coord);
    s.blockers.remove(l.coord);
    s.brush.remove(l.coord);
    rl.unloadMesh(l.piece.own);
    if (l.piece.seams) |m| rl.unloadMesh(m);
    if (l.props) |p| game.chunk.despawn(s.world, p);
    for (std.enums.values(Kind)) |kind| kind.pieces(s)[i].unload();
    var sprouts = l.sprouts;
    sprouts.deinit(s.gpa, grower);
    var decor = l.decor;
    decor.deinit(s.gpa);
    gen_free(l.bytes.ptr, l.bytes.len);
    s.loaded.swapRemove(i);
    s.stale = true;
}
