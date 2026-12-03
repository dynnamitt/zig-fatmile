# Tune log (todo)

What each drawn feature costs the GPU, and the knobs that set it. Every knob listed here
is meant to become a **Tunable**: a value the explorer can change while the game runs, to
test the look against the cost directly. Until then it's a constant in code.

How to keep it (CLAUDE.md asks for this):

- A change that makes a feature cost more or less GPU work gets a **log entry** (newest
  first) and an update to the feature's **table**. That covers triangles per prop or per
  cell, a new ring or level of detail, how many props are placed, how far a mesh is drawn,
  the loaded range, and draw calls.
- Give the triangles per unit, the knob that sets them, where it lives, and a count on
  the fixture chunk (`src/core/testdata/chunk_0_0.bin`, world chunk 0,0) where one
  applies. Say whether a number was measured or estimated.
- A change that only recolours or moves things, at the same triangle count, needs no
  entry unless it adds per-vertex or per-frame work.

Scale for the per-chunk numbers: a chunk is 127 cells (`world.chunk_radius` = 6, 4 m
hexes). `streaming.chunk_range` loads 2 rings of chunks round the player (19 chunks) and
keeps 3 (up to 37). The fog hides everything past `sky.fog_end` = 110 m.

## Budget snapshot

The fixture chunk, measured on 2026-12-02. It is a patchy chunk, with more shrooms than
most.

| what | tris per unit | units in the chunk | tris in the chunk | drawn |
|---|---|---|---|---|
| terrain, own tris | 14 per cell | 127 cells | 1,778 | always, to the fog |
| terrain, seam tris | — | 118 in the ring, a drawn subset | ≤ 118 | always |
| stones, far | 16 | 1,105 | 17,680 | sent to the fog; each shown to 250 × its reach |
| stones, near | 28 | 1,105 | 30,940 | within 20 m (+8 m kept) |
| shrooms, far (youth to ancient) | 48 | 7 | 336 | always, to the fog |
| shrooms, near | 96 | 7 | 672 | within 20 m (+8 m kept) |
| infant shrooms | 48 | 466 | 22,368 | within 37.5 m (+8 m kept); each shown to 250 × its cap reach |
| trees, far | 150–294 (by kind) | 9 | 1,734 | always, to the fog |
| trees, near | 1,086–1,878 (by kind) | 9 | 12,654 | within 20 m (+8 m kept) |
| dig burst chips | 4 per chip | 288 chips a burst | 1,152 a burst | 1.1 s per dig |
| sky | 2 | 1 quad | 2 | always, full screen |

Draw calls per chunk: terrain up to 2 (own and seams), stones up to 2 (far and near),
shrooms up to 3 (far, near and infants), trees up to 2 (far and near). Near meshes overlap the far ones in vertices
sent: within 20 m both meshes run their vertex shader, and `showRange` clips one of each
pair. The fixture view at the spawn point drew 23 meshes before shrooms and 38 after.

## Shrooms (`core.shroom_mesh`, `core.shrooms`, `core.Species`)

| knob | where | value | cost |
|---|---|---|---|
| near level | `shroom_mesh.tris(.near)` | 96 tris | per youth, adult and ancient within `near_distance` |
| far level | `shroom_mesh.tris(.far)` | 48 tris | per big shroom, to the fog; per infant |
| stem foot ring | `Species.foot_at` (0.15), `foot_light` (1.12) | +12 tris a shroom, both levels | remove the ring to save 12 per shroom |
| infant draw distance | `shroom_mesh.infant_distance` = `cull_per_metre` × the largest infant cap reach | 37.5 m | how far infant meshes are built, where the size cull ends the biggest infant |
| near/far switch | `PropMesh.near_distance` | 20 m | shared with stones |
| near mesh kept | `PropMesh.hysteresis` | 8 m | fewer rebuilds, more memory |
| infant density | `shrooms.Settings.max_cover` (0.015), `levels` ({0.55, 0.72}), `clump` (0.8) | 466 infants in the fixture | the biggest shroom cost |
| big shroom odds | `Species.Shape.odds` | youth 0.65, adult 0.17, ancient 0.1 | few, cheap |
| cap tone | `Species.tone` ({0.82, 1.15}), `tone_bias` (1) | 0 tris | a colour only |
| props per frame | `TerrainStream.prop_loads_per_frame` | 1 chunk | CPU and upload per frame, not tris |

## Trees (`core.tree_mesh`, `core.trees`, `core.Tree`, `core.gran`)

Tris per tree by kind (`Tree.Kind`, the gran presets), measured from `tree_mesh.Shapes`:

| kind | grows | levels | near | far |
|---|---|---|---|---|
| `perfect_xmas` | at or below `world.plain_height` (4 m) only | 12 | 1,878 | 294 |
| `golden_xmas` | between, a quarter of the non-slim | 9 | 1,626 | 222 |
| `furu` | between | 6 | 1,086 | 150 |
| `young_gran` | between | 7 | 1,266 | 174 |
| `slim_gran` | between, ever more likely, and only it from `slim_from` (16 m) up | 8 | 1,446 | 198 |
| `old_heavy` | between | 10 | 1,806 | 246 |

| knob | where | value | cost |
|---|---|---|---|
| near level | `gran.level` per level + `gran.stem` (6) | the union of 6 fronds, 120–156 tris a level | per tree within `near_distance`: the biggest per-prop cost in the game |
| far level | `tree_mesh` far shape: a 12-point star a level (24) + stem (6) | 150–294 | per tree, to the fog |
| levels | `gran.presets` (`Params.n`) | 4–12 | near ≈ 150, far 24 tris a level |
| density | `trees.Settings.odds` (0.8) × the grove `levels` ({0.55, 0.72}, the infants') of `noise` (scale 24) | 9 trees in the fixture; about 12 rolled a chunk on average | at most one a cell |
| spacing | `trees.Settings.spacing` (0.6), `tries` (8), `min_up` (0.82) | — | fewer fit with more spacing or a stricter slope |
| altitude | `trees.Settings.slim_from` (16 m), `world.plain_height` (4 m) | — | picks the kind, so the tris: slim is mid-cost |
| size | `Tree.Look.height`, `girth` (slim 0.7) | 2.2–9.5 m | 0 tris; bounds and blockers grow |
| near/far switch | `PropMesh.near_distance` | 20 m | shared with stones and shrooms |
| blocker | `Blockers.tree_skirt` | 0.55 × reach | CPU only: walk and aim tests |
| needle tone | `trees.Settings.tone` ({0.8, 1.15}), `tone_bias` (1, by `Species.leanTone`) | — | 0 tris, a colour only |
| needle colour | `trees.Settings.blue_from` (14 m), `blue_to` (24 m): green below, blue above, both between | — | 0 tris, a colour only |

## Stones (`core.stone_mesh`, `core.stones`)

| knob | where | value | cost |
|---|---|---|---|
| near level | `stone_mesh.tris(.near)` | 28 tris | per stone within `near_distance` |
| far level | `stone_mesh.tris(.far)` | 16 tris | per stone, to the fog |
| density | `stones.Settings.max_cover`, `levels`, `clump` | 1,105 stones in the fixture | the biggest prop cost per chunk; an overhanging stone's whole base counts to its own part's cover |
| overhang | `stones.Settings.inside` | 0.5 | centre at least this × reach inside its part; lower fits bigger stones, so fewer fill the cover |
| sizes | `stones.Settings.min_reach`, `max_reach`, `small_bias` | — | smaller stones: more of them for the same cover |
| draw distance | `PropMesh.far_distance` = `sky.fog_end` | 110 m | far mesh sent to the fog |
| size cull | `PropMesh.cull_per_metre` (250), `max_size` (1 m) | stone shown to 250 × reach (min about 19.7 m, after the alpha byte's rounding); 46 of 1,105 reach the fog | 0 B a vertex (alpha byte); vertices still sent, fragments saved |
| ground blend | `stone_mesh.ground_blend` | 0.55 | 0 tris, a colour only |

## Terrain and chunk seams (`core.ChunkMesh`, `TerrainStream`)

| knob | where | value | cost |
|---|---|---|---|
| tris per cell | apicult's `tri_sequence` | 14 | fixed by the generator |
| chunk size | `world.chunk_radius` | 6 (127 cells) | 1,778 own tris a chunk |
| seams | `Chunk.SeamKey.drawn` | ≤ 118 tris a chunk | todo: measure the drawn share |
| loaded range | `streaming.chunk_range` | load 2, keep 3 | 19 to 37 chunks of everything above |
| fog | `sky.fog_start`, `fog_end` | 40 m, 110 m | culls whole chunks past `fog_end` |
| aligned glow | `render/terrain.zig`: `aligned_bright` (0.25), `aligned_pulse` (0.15), `aligned_rate` (1 Hz) | 0 tris | 0 B a vertex (the colour's alpha byte, `ChunkMesh.colors`), a multiply and mix a fragment |
| line width | `render/terrain.zig`: `line_width`, `min_line_px` | 0.05 m, 1 px | 0 tris; fragment work is the same |
| line alpha | `render/terrain.zig`: `line_alpha` | 0.36 | one more `mix` a fragment |
| dig arrows | `render/arrows.zig`: `chevrons` (3), `duty` (0.5), `lean` (0.25), `width` (0.8), `shade` (0.4) × `ground_alpha` (0.5) / `rock_alpha` (0.7), `rate` (1.5 Hz), `core.dig.max_gaps` (6) | 0 tris | one more varying in the terrain and prop shaders; while the shovel can dig, a circle test a fragment, and a loop over up to 6 gaps inside the circle round them |

## Others

| feature | knob | where | value | cost |
|---|---|---|---|---|
| dig burst chips | chips a burst | `DigBurst.n_chips` | 288 × 4 tris | immediate mode, rebuilt every frame while alive |
| dig burst chips | lifetime | `DigBurst.lifetime` | 1.1 s | how long the cost lasts |
| sky | — | `render/Sky.zig` | 2 tris | fragment cost: every uncovered pixel |

## Log

### 2026-12-03: young gran in 7 levels

- `gran.presets` `young-gran` `n` 4 → 7, so its bottom level no longer stands out far
  past the next. Near 726 → 1,266 tris a tree, far 102 → 174. The fixture's 2 young gran:
  trees near 11,574 → 12,654, far 1,590 → 1,734. Measured (`tree_mesh.Shapes`).
- Needles one flat colour, and tree tones lean by height (`trees.Settings.tone_bias`):
  colour only.

### 2026-12-03: trees (gran)

- Trees grow in groves as common as the infant shrooms' patches (the same noise scale
  and levels, `world.tree_seed`), at most one a cell: 9 in the fixture chunk (furu 2,
  young 2, slim 3, old-heavy 2), about 12 rolled a chunk on average. Measured.
- Near: each level is the union of its 6 fronds (`gran.level`),
  726–1,878 tris a tree; 11,574 in the fixture, within 20 m (+8 m kept). Far: a closed
  12-point star a level and the stem, 102–294 a tree; 1,590 in the fixture, to the fog.
  Two draw calls more a chunk (far, and near while close). Measured.
- Infant-shroom *count* per tree was not copied: 466 trees a chunk would be about 875k
  near tris a chunk, and their canopies (about 2.5 m reach) would need more ground than
  the chunk has. Density is a knob (`trees.Settings.odds`, `levels`).
- They take the place of 1 stone in the fixture (1,103 → 1,102) and no infants.

### 2026-12-02: dig arrows (#40 appendix)

- While the shovel can dig, the terrain shader draws `>>>` chevrons along the gap quads to
  the dug cell's targets (up to 6), from uniforms: no tris, vertices or draw calls. One
  more varying (`local`, the xz offset from the eye) on every terrain vertex; a fragment
  outside a circle round the gaps (`arrowBound`, set on the CPU) skips the loop over them,
  which exits at once when there are none. Estimated.
- The stones carry them too, stronger (`rock_alpha`): the prop shader gets the same
  varying and loop; the shrooms' draws pass no arrows, so their loop exits at once.
- Digs go 0.5 m (was 1 m): no change in what is drawn.

### 2026-12-02: aligned flag in the colour's alpha byte (#40)

- The aligned flag rides in the terrain colour's alpha byte (0x00 aligned, 0xFF plain),
  no longer in raylib's bone-index attribute: 36 → 32 B a vertex, one VBO less per
  terrain mesh, about 21 KB a chunk, about 0.8 MB over 37 kept chunks. Estimated, from
  the #38 counts. No change in tris or draw calls.

### 2026-12-02: stones overhang, small props culled by size, softer lines

- Stones: `stones.Settings.inside` = 0.5 lets a stone's centre sit half its reach from its
  part's edge (was its whole reach), so it may hang over onto the next part. Bigger stones
  fit, so the same cover takes fewer: 1,231 → 1,105 in the fixture (far 19,696 → 17,680
  tris, near 34,468 → 30,940). Infants placed clear of them: 470 → 466. Measured.
- Size cull: a stone shows out to `PropMesh.cull_per_metre` (250) × its reach, an infant
  to 250 × its cap reach; big shrooms are not culled. The size rides in the prop colour's
  alpha byte (unused before): 0 B a vertex, a compare a vertex. Vertices are still sent;
  culled props are clipped whole, as `showRange` does. 46 of the fixture's 1,105 stones
  reach the fog; weighted by the screen area each covers out to its cutoff, about 20% of
  the stones' far fragments remain, and 31% of the infants' within 40 m. Estimated.
- Review fixes: infants built within 37.5 m, not 40 (`infant_distance` now follows the
  size cull, which already ended them there): fewer infant meshes built, none fewer drawn.
  A stone hanging over its part goes where a dig may have lowered the ground under it
  (`stones.clears`) or onto an infant of the next part; none of the fixture's 188
  overhanging stones meets an infant, so counts are unchanged. CPU only.
- Terrain: lines mix over the ground by `line_alpha` (0.36): one more `mix` a fragment.
  Thinner too: `line_width` 0.08 → 0.05 m, no change in cost.
- Stone colours lean to the ground's at their height (`stone_mesh.ground_blend`, 0.55): colour only.

### 2026-12-02: aligned quads and junctions glow (#38)

- No change in tris or draw calls.
- (Moved into the colour's alpha byte by #40: 0 B a vertex.) `ChunkMesh.aligned` goes up as raylib's bone-index attribute: 4 bytes a vertex (one
  used; raylib uploads no 1-byte attribute). Own mesh: 5,334 vertices, about 21 KB a chunk,
  about 0.8 MB over 37 kept chunks; seams add at most 354 vertices. Estimated.
- Fragments: one more varying, a `mix` and a multiply on every terrain fragment (no
  branch). The glow factor `1 + aligned_bright + aligned_pulse * sin(tau * aligned_rate *
  t)` is worked out once a frame on the CPU and set as the `alignedGlow` uniform.
  Estimated as negligible next to the line work.

### 2026-12-02: simplify pass

- Infants are now their own piece per chunk, with a box of their own. Before, they were culled by the box round all of a chunk's shrooms. The spawn view at -9.4, 13.7 draws 35 meshes, down from 38. Measured; tri counts are unchanged.
- A near mesh now reads only its own kind of prop from the ECS. This is CPU only.
- The stem foot ring now sits on the base-to-bulge line at both levels, so it no longer jumps at 20 m. Tri counts are unchanged.

### 2026-12-02: shroom colours (#27)

- Added a stem foot ring at 15% of the stem: **+12 tris a shroom**. Near goes from 84 to
  96, far from 36 to 48, and infants (far shape) from 36 to 48. In the fixture's infants
  that's +5,640 tris (16,920 → 22,560), drawn within 40 m only.
- Cap tone: no triangles. It's one random draw per shroom at placement and a colour scale
  in the mesh. It shifted where infants land, since later draws in the same stream moved.

### 2026-12-02: shrooms drawn (#27)

- Shroom meshes: near 84 tris and far 36 for youth, adults and ancients. Infants have the
  far shape only.
- Infants got their own mesh per chunk, built only within `infant_distance` (40 m). Built
  for every loaded chunk, the fixture's 470 infants would cost about 1 MB of vertex data a
  chunk.
- Shroom far meshes are built when a chunk gets its props. Near meshes follow the stones'
  near rule (20 m).
- Draw calls: up to 3 more per chunk. The spawn view went from 23 to 38. Frame time under
  software rendering stayed about the same (13–15 ms before, 14–16 ms after).

### Earlier (stones, terrain)

- Stones: near 28 tris, far 16, near within 20 m, from before this log. A placeholder
  until a stone change gets its own entry.
- Terrain: 14 tris a cell, plus the drawn seams. Placeholder.
