//! Loads and frees terrain chunks around the player, as `core.streaming`
//! plans: generates each with apicult-ffi's `ac_chunk` (Rust, linked into
//! both the native and the web build), parses it into `terrain`, uploads its
//! own mesh, and keeps per chunk one mesh of the seam tris `core.Chunk.SeamKey.drawn`
//! allows, which fill the gaps towards chunks that aren't loaded. The seam
//! meshes and the draw list (`pieces`) are rebuilt only when a chunk loads or
//! unloads. Each chunk's stones (`core.stones`) are spawned as entities
//! (`game.stone`) under one parent, a few frames after it loads at most
//! (`stone_loads_per_frame`, nearest first: new chunks load far off, in the
//! fog), and are deleted with it; a dig keeps them, but for the ones round
//! the dug cell. Its stone meshes: one at the far level, and one at the near
//! level while the eye is close (`core.StoneMesh.wantsNear`).
//! The world has no edge within any walkable distance
//! (`core.Hex.toLowerRes` works in f32, which drifts thousands of km out).
const std = @import("std");
const rl = @import("raylib");
const ecs = @import("zflecs");
const core = @import("core");
const game = @import("game");
const terrain_render = @import("render/terrain.zig");
const stone_render = @import("render/stones.zig");
const TerrainStream = @This();

/// Most chunks loaded per frame, so a border crossing never hitches.
pub const loads_per_frame = core.streaming.crossingLoads(core.streaming.chunk_range);
/// Most chunks given their stones per frame: placing, spawning and meshing
/// one chunk's stones costs about as much as generating its terrain.
pub const stone_loads_per_frame = 1;

const Loaded = struct {
    coord: core.Hex,
    bytes: []u8,
    /// Views into `bytes`.
    chunk: core.Chunk,
    mesh: rl.Mesh,
    /// Round `mesh`.
    bounds: core.Aabb,
    /// The seam groups in `seam_mesh`.
    seam_mask: core.Chunk.SeamMask = 0,
    /// One mesh of the seams in `seam_mask`; null while that is 0.
    seam_mesh: ?rl.Mesh = null,
    seam_bounds: core.Aabb = .empty,
    /// The parent of the chunk's stone entities (`game.stone`); null until
    /// they are spawned.
    stone_parent: ?ecs.entity_t = null,
    stones: stone_render.Piece = .{},
};

/// How the terrain is coloured and lit; dig bursts take their colour from it too.
pub const style: core.ChunkMesh.Style = .{};

/// apicult-ffi (`apicult-ffi/src/lib.rs`): HXCK bytes of chunk `q`, `r` with
/// `n_edits` stored edits of its own cells and entangled ring, freed with
/// `ac_free`; null (`out_len` 0, `out_err` an `AcError` code) if apicult
/// can't build it.
extern fn ac_chunk(chunk_radius: u32, hex_size: f32, max_height: f32, height_seed: u32, radius_seed: u32, q: i32, r: i32, edits: ?[*]const core.Edits.Edit, n_edits: usize, out_len: *usize, out_err: *u32) ?[*]u8;
extern fn ac_free(ptr: [*]u8, len: usize) void;

gpa: std.mem.Allocator,
/// Holds the stone entities; must outlive the stream.
world: *ecs.world_t,
terrain: core.Terrain,
/// The dug cells: every chunk is built from noise plus its edits.
edits: core.Edits,
/// Scratch for one chunk's edits, reused by every `load`.
edit_buf: std.ArrayListUnmanaged(core.Edits.Edit) = .empty,
/// Scratch for one chunk's stones, reused.
stone_buf: std.ArrayListUnmanaged(core.Stone) = .empty,
loaded: std.MultiArrayList(Loaded) = .empty,
/// Chunks that failed to load, so they aren't retried every frame.
broken: std.ArrayList(core.Hex) = .empty,
/// What to draw (before culling); rebuilt when a chunk loads or unloads.
pieces: std.ArrayList(terrain_render.Piece) = .empty,
/// Set when the loaded set changed and `pieces` or a seam mesh is out of date.
stale: bool = false,
/// Whether the current run of failed refreshes was logged, so a lasting
/// shortage logs once, not every frame.
refresh_failure_logged: bool = false,
/// Likewise for near stone meshes that failed to build.
near_failure_logged: bool = false,
material: rl.Material,
stone_material: stone_render.Material,

/// Call `deinit` before closing the window and before `world` ends.
/// `game.register` must have run on `world` before the first `update`.
pub fn init(gpa: std.mem.Allocator, world: *ecs.world_t) !TerrainStream {
    const material = try terrain_render.loadMaterial();
    errdefer rl.unloadMaterial(material);
    return .{
        .gpa = gpa,
        .world = world,
        .terrain = .init(gpa, core.world.chunk_radius, core.world.hex_size),
        .edits = .init(gpa, core.world.chunk_radius),
        .material = material,
        .stone_material = try .load(),
    };
}

pub fn deinit(s: *TerrainStream) void {
    while (s.loaded.len > 0) s.unload(0);
    s.loaded.deinit(s.gpa);
    s.broken.deinit(s.gpa);
    s.pieces.deinit(s.gpa);
    s.terrain.deinit();
    s.edits.deinit();
    s.edit_buf.deinit(s.gpa);
    s.stone_buf.deinit(s.gpa);
    rl.unloadMaterial(s.material);
    s.stone_material.unload();
}

/// Loads up to `budget` missing chunks round world point `x`, `z` and frees
/// those out of range; gives up to `stone_budget` loaded chunks their
/// stones, nearest first, and builds or frees near stone meshes for an eye
/// there; after any change, rebuilds the seam meshes that changed and the
/// draw list.
pub fn update(s: *TerrainStream, x: f32, z: f32, budget: usize, stone_budget: usize) void {
    var load_buf: [core.Hex.rangeCount(core.streaming.chunk_range.load)]core.Hex = undefined;
    var unload_buf: [core.Hex.rangeCount(core.streaming.chunk_range.keep)]core.Hex = undefined;
    const plan = core.streaming.plan(core.streaming.chunk_range, s.terrain.chunkAt(x, z), World{ .s = s }, s.loaded.items(.coord), budget, &load_buf, unload_buf[0..s.loaded.len]);
    for (plan.unload) |c| {
        s.unload(core.Hex.indexOf(s.loaded.items(.coord), c).?);
    }
    for (plan.load) |c| s.loadOrMarkBroken(c);
    for (0..stone_budget) |_| {
        const i = s.nearestWithoutStones(x, z) orelse break;
        s.addStones(i) catch {
            std.log.err("out of memory: chunk {d},{d} has no stones yet; retrying next frame", .{ s.loaded.items(.coord)[i].q, s.loaded.items(.coord)[i].r });
            break;
        };
    }
    s.updateNearStones(x, z);
    if (!s.stale) return;
    if (s.refresh()) {
        s.refresh_failure_logged = false;
    } else |_| if (!s.refresh_failure_logged) {
        std.log.err("out of memory: some terrain seams or the draw list are behind; retrying each frame", .{});
        s.refresh_failure_logged = true;
    }
}

/// The stone meshes to draw, one per loaded chunk: none while `pieces` is
/// behind (a failed `refresh` leaves it empty), so stones never stand on
/// terrain that isn't drawn.
pub fn stonePieces(s: *const TerrainStream) []const stone_render.Piece {
    return if (s.pieces.items.len == s.loaded.len) s.loaded.items(.stones) else &.{};
}

/// Rebuilds each chunk's seam mesh whose drawn seams changed, then `pieces`.
/// A chunk whose seam mesh fails to build draws no seams until a retry
/// works: its old mesh may hold seams a loaded owner now draws itself, and
/// drawing both would z-fight. `stale` then stays set, so the next `update`
/// retries. If `pieces` can't be rebuilt it is left empty: it may name
/// freed meshes.
fn refresh(s: *TerrainStream) error{OutOfMemory}!void {
    var complete = true;
    const set: core.Chunk.LoadedSet = .{ .coords = s.loaded.items(.coord) };
    const seam_meshes = s.loaded.items(.seam_mesh);
    const seam_bounds = s.loaded.items(.seam_bounds);
    for (s.loaded.items(.chunk), s.loaded.items(.seam_mask), seam_meshes, seam_bounds) |chunk, *mask, *mesh, *bounds| {
        const want = chunk.drawnSeams(set);
        if (want == mask.*) continue;
        if (mesh.*) |old| rl.unloadMesh(old);
        mask.* = 0;
        mesh.* = null;
        bounds.* = .empty;
        if (want == 0) continue;
        const cpu = core.ChunkMesh.buildSeams(s.gpa, &chunk, want, style) catch {
            complete = false;
            continue;
        };
        defer cpu.deinit(s.gpa);
        mask.* = want;
        mesh.* = terrain_render.upload(cpu);
        bounds.* = cpu.bounds();
    }

    s.pieces.clearRetainingCapacity();
    try s.pieces.ensureTotalCapacity(s.gpa, s.loaded.len);
    for (s.loaded.items(.mesh), s.loaded.items(.bounds), seam_meshes, seam_bounds) |mesh, bounds, seams, sb| {
        s.pieces.appendAssumeCapacity(.{ .bounds = bounds.join(sb), .own = mesh, .seams = seams });
    }
    if (!complete) return error.OutOfMemory;
    s.stale = false;
}

/// Builds a near stone mesh for each chunk close to an eye at `x`, `z`, and
/// frees those it has moved away from. A chunk whose near mesh can't be
/// built shows all its stones at the far level, and tries again next frame;
/// the first of a run of failures is logged.
fn updateNearStones(s: *TerrainStream, x: f32, z: f32) void {
    for (s.loaded.items(.stones), s.loaded.items(.stone_parent)) |*p, maybe_parent| {
        const parent = maybe_parent orelse continue;
        if (p.far == null) continue;
        const want = core.StoneMesh.wantsNear(p.bounds, x, z, p.near != null);
        if (want == (p.near != null)) continue;
        if (p.near) |m| {
            rl.unloadMesh(m);
            p.near = null;
            continue;
        }
        const cpu = s.stoneMesh(parent, .near) catch {
            if (!s.near_failure_logged) std.log.err("out of memory: some near stones show at the far level; retrying each frame", .{});
            s.near_failure_logged = true;
            continue;
        };
        defer cpu.deinit(s.gpa);
        p.near = stone_render.upload(cpu);
        s.near_failure_logged = false;
    }
}

/// The loaded chunk nearest world point `x`, `z` whose stones aren't spawned yet.
fn nearestWithoutStones(s: *const TerrainStream, x: f32, z: f32) ?usize {
    var best: ?usize = null;
    var best_d: f32 = std.math.inf(f32);
    for (s.loaded.items(.stone_parent), s.loaded.items(.bounds), 0..) |parent, bounds, i| {
        if (parent != null) continue;
        const d = bounds.distanceXz(x, z);
        if (d < best_d) {
            best = i;
            best_d = d;
        }
    }
    return best;
}

/// Places loaded chunk `i`'s stones, none on the parts round a dug cell,
/// spawns them and builds their far mesh.
fn addStones(s: *TerrainStream, i: usize) error{OutOfMemory}!void {
    s.stone_buf.clearRetainingCapacity();
    try core.stones.forChunk(.{}, s.loaded.items(.chunk)[i], &s.edits, s.gpa, &s.stone_buf);
    const parent = game.stone.spawnChunk(s.world, s.stone_buf.items);
    errdefer game.stone.despawnChunk(s.world, parent);
    // The stones just spawned are still in `stone_buf`.
    const cpu = try core.StoneMesh.build(s.gpa, s.stone_buf.items, .far, style);
    defer cpu.deinit(s.gpa);
    s.loaded.items(.stone_parent)[i] = parent;
    // A near mesh, if the eye is close, comes from `updateNearStones`.
    s.loaded.items(.stones)[i] = .{ .bounds = cpu.bounds(), .far = stone_render.upload(cpu) };
}

/// Hands chunk `i`'s stones (entities and meshes) to the caller, leaving it none.
fn takeStones(s: *TerrainStream, i: usize) struct { ?ecs.entity_t, stone_render.Piece } {
    defer {
        s.loaded.items(.stone_parent)[i] = null;
        s.loaded.items(.stones)[i] = .{};
    }
    return .{ s.loaded.items(.stone_parent)[i], s.loaded.items(.stones)[i] };
}

fn freeStoneMeshes(p: stone_render.Piece) void {
    if (p.far) |m| rl.unloadMesh(m);
    if (p.near) |m| rl.unloadMesh(m);
}

/// After a dig of `cell`, gives reloaded chunk `i` back its stone entities
/// under `parent`, but for those on parts touching `cell`, and rebuilds its
/// far mesh from them (its near mesh comes from `updateNearStones`).
fn keepStones(s: *TerrainStream, i: usize, parent: ecs.entity_t, cell: core.Hex) error{OutOfMemory}!void {
    s.loaded.items(.stone_parent)[i] = parent;
    try game.stone.despawnWhere(s.world, parent, s.gpa, Cleared{ .terrain = &s.terrain, .cell = cell });
    const cpu = try s.stoneMesh(parent, .far);
    defer cpu.deinit(s.gpa);
    s.loaded.items(.stones)[i] = .{ .bounds = cpu.bounds(), .far = stone_render.upload(cpu) };
}

/// The stones a dig of `cell` clears (`core.stones.clearedBy`).
const Cleared = struct {
    terrain: *const core.Terrain,
    cell: core.Hex,

    pub fn despawns(c: Cleared, stone: core.Stone) bool {
        return core.stones.clearedBy(.{}, c.terrain, c.cell, stone);
    }
};

/// The mesh of the stone entities under `parent` at level `lod`.
fn stoneMesh(s: *TerrainStream, parent: ecs.entity_t, lod: core.StoneMesh.Lod) error{OutOfMemory}!core.StoneMesh {
    s.stone_buf.clearRetainingCapacity();
    try game.stone.collect(s.world, parent, s.gpa, &s.stone_buf);
    return core.StoneMesh.build(s.gpa, s.stone_buf.items, lod, style);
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
    const w = core.world;
    s.edit_buf.clearRetainingCapacity();
    try s.edits.forChunk(coord, &s.edit_buf, s.gpa);
    var len: usize = 0;
    var err: u32 = 0;
    const edits = s.edit_buf.items;
    const ptr = ac_chunk(w.chunk_radius, w.hex_size, w.max_height, w.height_seed, w.radius_seed, coord.q, coord.r, edits.ptr, edits.len, &len, &err) orelse {
        std.log.err("apicult can't build chunk {d},{d}: error {d} (apicult-ffi's AcError)", .{ coord.q, coord.r, err });
        return error.GeneratorFailed;
    };
    const bytes = ptr[0..len];
    errdefer ac_free(bytes.ptr, bytes.len);
    const chunk = try core.Chunk.parse(bytes);
    if (!chunk.coord.eql(coord)) return error.WrongChunk;

    const cpu = try core.ChunkMesh.build(s.gpa, chunk, style);
    defer cpu.deinit(s.gpa);
    try s.loaded.ensureUnusedCapacity(s.gpa, 1);
    try s.terrain.insert(chunk);
    // Its seam mesh comes from the next `refresh`, its stones from `update`.
    s.loaded.appendAssumeCapacity(.{ .coord = coord, .bytes = bytes, .chunk = chunk, .mesh = terrain_render.upload(cpu), .bounds = cpu.bounds() });
    s.stale = true;
}

/// Whether `dig` would lower `cell`: it's loaded and above `core.world.min_height`.
pub fn canDig(s: *const TerrainStream, cell: core.Hex) bool {
    const h = (s.terrain.faceRim(cell) orelse return false)[0].y;
    return core.Edits.dug(h) != h;
}

/// Digs `cell`: stores it `core.Edits.dig_depth` lower (down to
/// `core.world.min_height`) and rebuilds every loaded chunk whose layout
/// holds it, 1 to 3 (apicult's consumer rule 3), each from noise plus its
/// edits; their stones stay, but for those on the parts round the dug cell. Call it
/// between ECS steps, never during one (systems read the terrain), and
/// before `update`, whose refresh rebuilds the seams and the draw list for
/// the reloaded chunks.
/// @param cell {core.Hex} a loaded cell; any other is ignored.
/// @returns {?[6]core.Vec3} the cell's face rim before the dig, or null if
///   nothing was dug (not loaded, or already at `core.world.min_height`).
pub fn dig(s: *TerrainStream, cell: core.Hex) error{OutOfMemory}!?[6]core.Vec3 {
    if (!s.canDig(cell)) return null;
    const rim = s.terrain.faceRim(cell).?;
    try s.edits.set(cell, core.Edits.height, core.Edits.dug(rim[0].y));
    var buf: [3]core.Hex = undefined;
    for (s.edits.chunksHolding(cell, &buf)) |c| {
        const i = core.Hex.indexOf(s.loaded.items(.coord), c) orelse continue;
        // Its stones outlive the reload: placement is seeded per part, so
        // only those on parts round the dug cell change, and they go.
        const parent, const old = s.takeStones(i);
        freeStoneMeshes(old);
        s.unload(i);
        // Not `broken` on a failure: it loaded before, so leave it to
        // `update`, which retries it (nearest first) and marks it broken
        // only if that fails too.
        s.load(c) catch |err| {
            std.log.err("terrain chunk {d},{d}: {t}; reloading after the dig", .{ c.q, c.r, err });
            if (parent) |p| game.stone.despawnChunk(s.world, p);
            continue;
        };
        const p = parent orelse continue; // not spawned yet: `update` will
        s.keepStones(s.loaded.len - 1, p, cell) catch {
            // Start over within `update`'s budget.
            std.log.err("out of memory: chunk {d},{d}'s stones will be placed again", .{ c.q, c.r });
            game.stone.despawnChunk(s.world, p);
            freeStoneMeshes(s.takeStones(s.loaded.len - 1)[1]);
        };
    }
    return rim;
}

/// Frees chunk `i`. `pieces` still names its meshes until the next `refresh`.
fn unload(s: *TerrainStream, i: usize) void {
    const l = s.loaded.get(i);
    s.terrain.remove(l.coord);
    rl.unloadMesh(l.mesh);
    if (l.seam_mesh) |m| rl.unloadMesh(m);
    if (l.stone_parent) |p| game.stone.despawnChunk(s.world, p);
    freeStoneMeshes(l.stones);
    ac_free(l.bytes.ptr, l.bytes.len);
    s.loaded.swapRemove(i);
    s.stale = true;
}
