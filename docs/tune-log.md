# Tune log (todo)

What each drawn feature costs the GPU, and the knobs that set it. Every knob listed here
is meant to become a **Tunable**: a value the explorer can change while the game runs, to
test the look against the cost directly. The fields of a `Pool` and of `core.Traits` are:
change them in a `-Dexplorer` build and press G (CLAUDE.md, "Explorer"). The others are
still constants in code.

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

The fixture chunk, measured on 2026-12-02; stones and infants on 2026-12-21
(before trees, which take a few of their places), trees on 2026-12-23, undergrowth on
2026-12-25, trees again that day, by biome (91 of the chunk's cells are yellow, 36 cyan); stones and
shrooms again on 2026-12-30, by biome, with its trees standing; stones, infants and shrooms
again on 2026-12-31 (decor), neutral, trees standing.

| what | tris per unit | units in the chunk | tris in the chunk | drawn |
|---|---|---|---|---|
| terrain, own tris | 14 per cell | 127 cells | 1,778 | always, to the fog |
| terrain, seam tris | — | 118 in the ring, a drawn subset | ≤ 118 | always |
| trees, far | 1,886 on average here | 3 | 5,658 | always, to the fog |
| trees, near | 4,440 on average here | 3 | 13,321 | within 30 m (+8 m kept) |
| trees, near, full pine needles on | 5,492 on average here | 3 | 16,477 | instead of the above |
| undergrowth, far | 415 on average here, 540 over 19 chunks | 5 | 2,077 | sent to the fog; each shown to 100 m per m of its height |
| undergrowth, near | 989 on average here, 1,060 over 19 chunks | 5 | 4,946 | within 15 m (+8 m kept) |
| stones, far (entities, reach ≥ 0.25 m) | 16 | 203 | 3,248 | sent to the fog; each shown to 250 × its reach |
| stones, near (entities) | 28 | 203 | 5,684 | within 20 m (+8 m kept) |
| pebbles, far (decor, reach < 0.25 m, no entity) | 16 | 388 | 6,208 | in the stones' mesh, as above |
| pebbles, near (decor) | 28 | 388 | 10,864 | in the stones' mesh, as above |
| shrooms, far (youth to ancient) | 48 | 7 | 336 | always, to the fog |
| shrooms, near | 96 | 7 | 672 | within 20 m (+8 m kept) |
| infant shrooms (decor, no entity) | 48 | 24 | 1,152 | within 37.5 m (+8 m kept); each shown to 250 × its cap reach |
| dig burst chips | 4 per chip | 288 chips a burst | 1,152 a burst | 1.1 s per dig |
| sky | 2 | 1 quad | 2 | always, full screen |

Pebbles and infants are not flecs entities: they are in the stones' and infants' pieces all the same, so draw calls are unchanged.

Draw calls per chunk: terrain up to 2 (own and seams), trees up to 2,
undergrowth up to 2, stones up to 2 (far and near),
shrooms up to 3 (far, near and infants). Near meshes overlap the far ones in vertices
sent: within 20 m both meshes run their vertex shader, and `showRange` clips one of each
pair. The fixture view at the spawn point drew 23 meshes before shrooms and 38 after.

## Biomes (`core.Traits`)

What each biome changes, in `Traits.biomes`; the pools below are what it changes it from.
Props on the fixture chunk with the biome forced on all of it, trees where they stand there
(measured). With neutral traits it has 591 stones (203 entities, 388 pebbles), 24 infants, 7 older shrooms and 5 young trees
(measured, 2026-12-31; trees standing).

| biome | its extremes | on the fixture chunk | cost |
|---|---|---|---|
| blue | `TreePose.droop` 1–12 and `TreeGrowth.air` 0.12; `Stones` `amount` 0.3, `spread` -0.12; `YoungTrees` `amount` 3, `spread` 1 m | 59 stones, 25 young trees | stones a tenth; young trees up to 5 times, the dearest of them all in a wood |
| purple | `TreePose` `lean` 0–20°, `bend` 35–110°, `bends` 1.5–5, `air` 0.5; quartz × 15; `YoungTrees.amount` 0 | 594 stones, no young trees | the least: no undergrowth, for trees of a few more tris |
| red | `Stones` `amount` 2, `spread` 0.04; malachite × 8; every shroom's `amount` 0 (and `droop` -1–4) | 1,427 stones, no shrooms | stones 2.4 times (+13,328 tris far), all shrooms saved |
| yellow | `TreeGrowth.size` 0.33 (`air` 0.33); `Stones` `amount` 2, `size` 1.6; sulphur × 12 | 554 stones (326 entities, 228 pebbles), 25 infants | stones: 326 entities 5,216 far, 9,128 near (203: 3,248, 5,684 neutral), mean reach of all stones 1.45 × plain (0.342 / 0.235 m), stone cover (sum of reach²) 79.7 vs 40.8; no infant carpet |
| cyan | `ShroomAncient` `amount` 10, `spread` 0.15; `ShroomAdult` `amount` 3, `spread` 0.1; `Stones` `amount` 0.5, `spread` -0.05; rhodonite × 12 | 223 stones, 14 ancients, 13 adults | far fewer stones (-5,936 far); an older shroom is 48 tris, 96 near |

`Stones.amount` below 1 barely thins stones, as any part with some cover gets at least one:
a `spread` below 0 does. The minerals are colours, 0 tris.

## Trees (`core.tree_mesh`, `core.trees`, `gen-ffi/src/flora.rs`)

| knob | where | value | cost |
|---|---|---|---|
| tris per tree | `KINDS` in flora.rs: each habit's `form.depth`, `kids` and above all `minR` (the thinnest twig, 0.18–0.3) | near about 3,200 on average (3,800 with full pine needles), far 1,670 | flora sweeps one tube per axis, twigs with 3 sides; a thicker `minR` ends the branches sooner. Dead stubs are cut out |
| droop | `KINDS` in flora.rs: `gravity` | 0.1–0.3 | 0 tris; more droop and fewer pines fit the ground |
| droop by biome | `Traits.TreePose.droop`, times `gravity` | red -1–4, blue 1–12, else 1 | about 0 tris; CPU: 3.1 seeds a cell in red, 6.4 in blue, 2.3 in cyan |
| bends by biome | `Traits.TreePose`: `lean`, `bend`, `bends` | purple 0–20°, 35–110°, 1.5–5; else none | a bent trunk needs more rings: 6% more tris near, 15% far; 4.1 seeds a cell |
| size by biome | `Traits.TreeGrowth.size` | yellow 0.33 | 0 tris: the same tree, smaller, and drawn to the fog all the same |
| air under branches | `Traits.TreeGrowth.air`, of `ground.head_height` | blue 0.12, purple 0.5, yellow 0.33, else 1 | less: fewer seeds tried, more trees the walker wades through |
| how strange | flora.rs: `Looks::strange`, for a tree with a pose of its own | past its species' `Looks`: 3/5 of the cards, foliage 0.15 lower and 0.25 further off the foot, 0.35 wider (over its height), 10 trunk radii shorter | CPU: tighter, and more seeds are refused |
| crown | `trees.Pool.max_crown` | 16 m | wider than this and the seed is dropped; the most `CellField` allows |
| seeds a cell | `trees.Pool.max_seeds` | 24 | CPU: 2–6.4 are tried on average, by biome; none of 765 cells stayed bare. From the 13th on a pose goes back towards the plain tree |
| seeds a frame | `TerrainStream.tree_seeds_per_frame` | 2 | CPU: at most 0.9 ms a seed natively. In the thickest woods a chunk waits up to 47 frames for its trees, still past the fog |
| foliage | `KINDS` in flora.rs: `foliage` density, `perTip`; `widen` (45 for needles: how wide a tuft opens; 1.5 for leaves) | a tuft a needle card, 2 tris a leaf, turned to the eye by the shader (`PropMesh.asides`, 16 B a vertex) | `widen` costs fragments only, and a wider tuft needs more room over the ground |
| needles a tuft | `tree_mesh.far_needles` (3), `near_needles` (6), `full_needles` (9) | 1 tri each | about 430 tufts a pine: each step of `far_needles` is 430 tris a pine to the fog, of the others 430 within 30 m, sent whole at any distance |
| full pine needles | `TerrainStream.full_needles` (menu, N) | off | on: up to `full_needles` a tuft within 30 m (`tree_mesh.Lod.near_full`), else up to `near_needles` |
| needle years | `KINDS` in flora.rs: `foliage` `years` | 3 | the third year is the old, yellow and red ones near the trunk: about 7% of a pine's tufts |
| needle width | `tree_mesh.needle_width` (0.22 of the tuft), narrowed by `tree_mesh.needleWidth` | full at `near_distance`, down to `tree_mesh.leastWidth` of it: half from 15 m in, a third from 10 m in with full needles | 0 tris; a few operations a vertex |
| odds | `trees.Pool.wood_odds` | 0.55 | per cell in the thick of a wood; the main knob for how dense woods get |
| woods | `trees.Pool.wood_scale` (220 m), `trees.Pool.wood_levels` ({0.49, 0.6}) | | a lower first level: less open ground, more trees everywhere |
| clumps | `trees.Pool.clump_scale` (25 m), `trees.Pool.clump_levels` ({0.45, 0.6}), `trees.Pool.between_clumps` (0.06) | | more between the clumps: fuller woods |
| lone trees | `trees.Pool.lone_odds` | 0.004 | per cell anywhere, fewer on wide tops: about 1 in 3 chunks |
| spacing | `trees.Pool.spacing` | 2 steps kept clear between species | one species stands side by side, so this caps mixed woods only |
| which hexes | `trees.Pool.hex_tops` ({1, 2.6} m), `trees.Pool.wide_top_odds` (0.2) | full odds on small tops, a fifth on wide ones | higher: more cells grow trees |
| species | `trees.Pool.pine_odds` ({0.25, 0.92}) between `trees.Pool.pine_heights` ({2, 24} m) | | pines take over with height |
| tree size | `trees.Pool.height_range`, `height_bias`, `min_trunk` | 8–28 m, half under 14 m | 0 tris: the same tree, larger; wide crowns run into `max_crown`. On wide tops `min_trunk` often sets the height (`docs/trees-plan.md`, side note) |
| natural look | flora.rs: `TREE` (a `Looks`: `height`, `min_cards`, `bare`, `max_offset`), `max_reach` | | CPU: about 45% of the seeds are refused by it |
| trunk margin | `trees.Pool.trunk_margin` | at least 0.2 of the top's radius left bare | only the thickest trunks feel it |
| far wood | `KINDS` in flora.rs: `far_twig` | branches from 0.3 (pine) and 0.25 (broadleaf) of the trunk's radius up | 0.35 for the broadleaf saves about 300 tris a tree, but limbs in view pop at the switch |
| dissolve | `PropMesh.dissolve_distance` | the last 15 m before the fog's end | 0 tris; a dither test per pixel of every prop, and `discard` in its shader. Must stay above 0 |
| near trees a frame | `TerrainStream.heavy_meshes_per_frame` | 1 chunk | CPU and upload per frame, not tris; the others wait at the far level |
| level of detail | `tree_mesh.near_distance` | 30 m | nearer: fewer full trees; the far wood is short of thin branches only |

## Undergrowth (`core.undergrowth`, `core.Sprouts`, `core.tree_mesh`, `gen-ffi/src/flora.rs`)

Ten young species, drawn as the trees are.

| knob | where | value | cost |
|---|---|---|---|
| plants a tree | `undergrowth.Pool.companions` | 0–4 | the main knob: about 1.9 plants a tree. It follows the trees' odds, so a change of those moves both |
| where round the tree | `undergrowth.Pool.round_trunk` (0.8–10 m), `clump` (0.5), `beside` (0.8–2.6 m), `undergrowth.farthest` (14 m) | | tighter: more find no room |
| crowding | `undergrowth.Pool.crowding` | 0.45 of both reaches | higher: fewer plants in a clump |
| under branches | `undergrowth.Pool.height_tries` | 4 | CPU: heights tried, down to the species' least, before a plant is left out |
| which species | `undergrowth.kinds` (`pine`, `broadleaf`, `low`, `high`, `steepest`), `undergrowth.Pool.patch_scale`, `patch_levels`, `between_patches` | | a pine species costs the most up close, a tuft the least |
| plant size | `undergrowth.kinds` (`height`), `undergrowth.Pool.height_bias`, `most_of_tree` (0.5 of its tree) | 0.4–4 m | 0 tris: the same plant, larger; a taller one shows from further away |
| tris per plant | `KINDS` in flora.rs, from the third on: `depth`, `kids`, `min_r`, `far_twig` | near about 1,060, far 540 | as for trees; `far_twig` drops the wood that foliage hides |
| size cull | `undergrowth.cull_size` | 0.4 of the height, × `PropMesh.cull_per_metre` | vertices still run; saves fragments |
| level of detail | `undergrowth.near_distance` | 15 m | half the trees' |
| seeds a plant | `undergrowth.max_seeds` | 4 | CPU: then the plant is left out |
| seeds a frame | `TerrainStream.sprout_seeds_per_frame` | 3 | CPU: 0.04–0.2 ms a seed natively, 0.9 at worst; a chunk shows its undergrowth once all of it is grown |

## Shrooms (`core.shroom_mesh`, `core.shrooms`, `core.ShroomPool`, `shroom.Species`)

| knob | where | value | cost |
|---|---|---|---|
| near level | `shroom_mesh.tris(.near)` | 96 tris | per youth, adult and ancient within `near_distance` |
| far level | `shroom_mesh.tris(.far)` | 48 tris | per obstacle shroom, to the fog; per infant |
| stem foot ring | `Species.foot_at` (0.15), `foot_light` (1.12) | +12 tris a shroom, both levels | remove the ring to save 12 per shroom |
| infant draw distance | `shroom_mesh.infant_distance` = `cull_per_metre` × the largest infant cap reach | 37.5 m | how far infant meshes are built, where the size cull ends the biggest infant |
| near/far switch | `PropMesh.near_distance` | 20 m | shared with stones |
| near mesh kept | `PropMesh.hysteresis` | 8 m | fewer rebuilds, more memory |
| infant rings | `ShroomPool.Infants.ring_max` (12), `ring_scatter` (0.8 m), `small_bias` (1) | each youth, adult and ancient draws 0..`ring_max` infants at stem reach + margin + u × `ring_scatter`; 24 in the fixture (25 yellow) | 48 tris each, within 37.5 m; was the biggest shroom cost (270 neutral) |
| obstacle shroom odds | `ShroomPool.odds` | youth 0.65, adult 0.17, ancient 0.1 | few, cheap |
| cap tone | `Species.tone` ({0.82, 1.15}), `tone_bias` (1) | 0 tris | a colour only |
| props per frame | `TerrainStream.prop_loads_per_frame` | 1 chunk | CPU and upload per frame, not tris |

## Stones (`core.stone_mesh`, `core.stones`, `rock.minerals`)

| knob | where | value | cost |
|---|---|---|---|
| near level | `stone_mesh.tris(.near)` | 28 tris | per stone within `near_distance` |
| far level | `stone_mesh.tris(.far)` | 16 tris | per stone, to the fog |
| density | `stones.Pool.max_cover` (0.045), `levels` ({0.52, 0.72}), `clump` (0.6) | 591 stones in the fixture, neutral (554 yellow) | the biggest prop cost per chunk; an overhanging stone's whole base counts to its own part's cover |
| overhang | `stones.Pool.inside` | 0.5 | centre at least this × reach inside its part; lower fits bigger stones, so fewer fill the cover |
| decor cut | `stones.Pool.decor_reach` | 0.25 m | stones below it are pebbles: 388 of 591 neutral, drawn in the same pieces, but no entity, focus, outline or pick-up (CPU, not tris) |
| size by biome | `Traits.Stones.size` | yellow 1.6 | × `min_reach` and `max_reach`: bigger, so fewer pebbles, same tris per stone |
| sizes | `stones.Pool.min_reach`, `max_reach`, `small_bias` | 0.12 m, 0.6 m, 1.5 | smaller stones: more of them for the same cover |
| draw distance | `PropMesh.far_distance` = `sky.fog_end` | 110 m | far mesh sent to the fog |
| size cull | `PropMesh.cull_per_metre` (250), `max_size` (1 m) | stone shown to 250 × reach (min about 30 m); those of 0.44 m and up reach the fog | 0 B a vertex (alpha byte); vertices still sent, fragments saved |
| ground blend | `rock.Material.ground_blend`, per mineral in `rock.minerals` | basalt 0.55, quartz 0.1, the others 0.25 | 0 tris, a colour only |
| mineral mix | `stones.Pool.minerals` | basalt 11, quartz 3, malachite, rhodonite and sulphur 2 each | 0 tris, a colour only |

## Terrain and chunk seams (`core.ChunkMesh`, `TerrainStream`)

| knob | where | value | cost |
|---|---|---|---|
| tris per cell | apicult's `tri_sequence` | 14 | fixed by the generator |
| chunk size | `world.chunk_radius` | 6 (127 cells) | 1,778 own tris a chunk |
| seams | `Chunk.SeamKey.drawn` | ≤ 118 tris a chunk | todo: measure the drawn share |
| loaded range | `streaming.chunk_range` | load 2, keep 3 | 19 to 37 chunks of everything above |
| fog | `sky.fog_start`, `fog_end` | 40 m, 110 m | culls whole chunks past `fog_end` |
| aligned glow | `render/glow.zig`: `aligned_bright` (0.25), `aligned_pulse` (0.15), `aligned_rate` (1 Hz) | 0 tris | 0 B a vertex (the colour's alpha byte, `ChunkMesh.colors`), a multiply and mix a fragment |
| line width | `render/terrain.zig`: `line_width`, `min_line_px` | 0.05 m, 1 px | 0 tris; fragment work is the same |
| line alpha | `render/terrain.zig`: `line_alpha` | 0.36 | one more `mix` a fragment |
| dig arrows | `render/arrows.zig`: `pad` (0.08), `lean` (0.3), `thick` (0.16), `tip_from` (0.4), `shade` (0.4) × `ground_alpha` (0.5) / `rock_alpha` (0.7), `outline` (0.4), `rate` (0.9 Hz), `fade` (0.15), `core.dig.max_targets` (6) | 0 tris | one more varying in the terrain and prop shaders; while the shovel can dig, a circle test a fragment, and a loop over up to 6 targets inside the circle round the dug cell's face |

## Ink (`core.ink`, `render/Ink.zig`), toon look only

| knob | where | value | cost |
|---|---|---|---|
| the pass | `render/Ink.zig` | toon on and depth textures available | 0 tris; the 3D scene into an RGBA8 colour texture + a depth texture at screen size, then one full-screen draw: 5 depth and 1–3 colour reads a pixel |
| edge | `core.ink.edge_min` | 0.05 | fragment work only |
| width | `core.ink.near_px`, `far_px`, `thin_to` | 2 px, 1 px, 30 m | fragment work only (sample offsets) |
| ink colour | `core.ink.shade` | 0.3 × the colour under it | none |
| hex lines in ink | `render/terrain.zig` `inkLines` (toon) | `core.ink.shade`, solid | one more `mix` a fragment |

## Others

| feature | knob | where | value | cost |
|---|---|---|---|---|
| dig burst chips | chips a burst | `DigBurst.n_chips` | 288 × 4 tris | immediate mode, rebuilt every frame while alive |
| focus outline | sticker tris (O key) | `core.Sticker` (`max_turn` 30°) + `props.nearMesh` | border: the silhouette's corners + up to 10 a piece (a shroom has 2); redraw: stone 28, shroom 96 | immediate mode, rebuilt every frame; one more draw for the redraw |
| focus outline | hull tris | `core.Hull` (`stone_mesh.tris(.near)` + `floor_tris`; `shroom_mesh.tris`) | stone 32, shroom 96 | one draw while a prop is in focus |
| focus outline | width | `render/outline.zig`: `width` | 0.005 of the distance | fragments only |
| dig burst chips | lifetime | `DigBurst.lifetime` | 1.1 s | how long the cost lasts |
| sky | — | `render/Sky.zig` | 2 tris | fragment cost: every uncovered pixel |

## Log

### 2026-12-31: toon look: bands and ink (#85)

- Bands (`core.ChunkMesh.Style.toon`): colours only, the same tris. No change.
- Ink: one full-screen pass while the toon look is on (`render/Ink.zig`): the scene renders
  into a screen-sized colour + depth texture pair (about 8 B a pixel), then 5 depth and up to
  3 colour reads a pixel. One more draw call a frame. Off without depth textures. Estimated,
  not measured (frame time not taken).
- Terrain lines in ink: one more `mix` a fragment. Focus outline: the hull's colour uniform is
  set each draw.

### 2026-12-31: pebbles and infants are decor, not entities (#84)

- Stones under `stones.Pool.decor_reach` (0.25 m) and infant shrooms are kept per chunk
  (`TerrainStream` `Loaded.decor`), not as flecs entities. They are in the same `stones` and
  `infants` pieces: draw calls are unchanged, tris per prop too. Neutral fixture: 591 stones,
  of which 203 entities and 388 pebbles. Measured.
- Infants: the carpet is gone; each youth, adult and ancient draws 0..`ShroomPool.Infants.ring_max`
  (12) of them at stem reach + margin + u × `ring_scatter` (0.8 m). Neutral fixture 270 → 24
  infants (far 12,960 → 1,152 tris). `ShroomInfant` now scales `ring_max` and `spread` adds to
  `ring_scatter`. `max_cover`, `levels`, `clump` and `attempts` of `Infants` are gone. Measured.
- Yellow: no infant carpet; stones `amount` 2, `Traits.Stones.size` 1.6. Fixture, yellow
  everywhere: infants 828 → 25 (far 39,744 → 1,200 tris); stones 591 → 554, with 326 entities
  (far 5,216, near 9,128) and 228 pebbles (far 3,648, near 6,384); mean reach of all stones 1.45 × plain
  (0.342 / 0.235 m) and stone cover (sum of reach²) 79.7 vs 40.8 neutral. Measured.
- Entities and decor on the neutral fixture, tris far / near: stone entities 3,248 / 5,684,
  pebbles 6,208 / 10,864, infants 1,152, shrooms 336 / 672. Measured.

### 2026-12-30: two to four extremes a biome

- `Traits.biomes` (`core.Traits`) now also changes how many stones, shrooms and young trees stand in a
  biome and which mineral is common; the trees are as they were. The numbers that were constants of
  `trees`, `stones`, `shrooms` and `undergrowth` moved into their `Pool`s and kept their values.
- With neutral traits every prop is where it was: compared bit for bit on the fixture chunk, for 4
  world seeds and 2 densities of trees.
- Three spots of each biome in the default world, the 19 chunks loaded round each, which often reach into
  the next biomes. Neutral → its own traits, far tris in thousands. Measured.

| biome | stones | infants | adults and ancients | young trees | what changed most, far tris |
|---|---|---|---|---|---|
| blue | 11.5k → 1.5–3.1k | 6.9–7.1k → 6.8–9.2k | 28–49 → 32–64 | 119–196 → 228–541 | stones 184 → 24–50, undergrowth 69–110 → 124–299 |
| purple | about the same | about the same | about the same | 118–151 → 0–22 | undergrowth 67–84 → 0–11 |
| red | 11.0–11.5k → 23.6–27.1k | 7k → 0.1–0.9k | 33–41 → 0–5 | about the same | stones 180 → 377–433 |
| yellow | 11.2–11.8k → 11.5–13.0k | 6.4–6.9k → 16.7–18.4k | about the same | about the same | infants 309–333 → 802–882, if all were within 37.5 m |
| cyan | 11.3–12.4k → 5.0–6.0k | 6.6–7.2k → 6.6–8.6k | 28–46 → 355–419 | about the same | stones 190 → 79–96, shrooms 8 → 22–25 |

- Tried and dropped as too dear: red stones at 2.5 / 0.06 (about 40k stones), yellow infants at
  2.5 / 0.08 (about 28k).
- CPU: all 19 chunks at once, as a regrow does (G, `-Dexplorer`), take 0.3–0.8 s natively. Measured.
- No draw calls were added.
- Not measured: frame rate on a real GPU.

### 2026-12-25: every biome its own trees

- `Growth.biomes`: red trees vary in droop, blue ones hang, the most and the lowest, purple ones have leaning and
  bent trunks, yellow ones are 0.33 of the size; cyan ones are as their seeds have them.
- World 43's spawn chunks with every biome forced on them in turn, 153 cells each, average tris a tree
  near / far: cyan 3,236 / 1,641, red 3,306 / 1,656, blue 3,120 / 1,594, purple 3,436 / 1,882, yellow
  3,298 / 1,667. Trees on the chunks: 114 in each. Measured.
- The lowest branch is 1.9 m over the foot on average in blue (71% of its trees reach below head height),
  2.6 in purple, 3.1 in red, 3.2 in cyan, 1.0 in yellow, whose trees are small. Measured.
- World 43 as it is, 19 chunks: 114 trees, 193,752 far (190,474 before), 375,407 if all were near
  (367,793). Fixture chunk: 5,658 far (4,050), 13,321 near (9,487), on 3 cells as before: the
  same with cyan forced on it, so not the biome's doing. A bare trunk may now lean
  where only an upright one fitted, so a few cells grow an earlier seed (the 19 chunks all in
  cyan: 192,541 far). Undergrowth there as before, 117,915 far
  over the 19 chunks (118,231). Measured.
- CPU: loading all 19 chunks at once, trees and all, takes 0.27 s natively in cyan, 0.7 in purple,
  whose trunks are posed. Measured.
- A trunk now blocks as 8 cylinders along its line (`TreeShape.n_sections`), not 1. Not measured.
- Not measured: frame rate on a real GPU.

### 2026-12-25: undergrowth

- Ten species of young plants keep the trees company, about two to a tree, on every kind of
  ground. World 43: 234 plants to 122 trees over the 27 chunks loaded.
- The 19 chunks round its spawn point: 220 plants, at most 23 a chunk; 118,231 tris far, 233,760 if
  all were near. The fixture chunk: 5 plants, 2,077 far, 4,946 near. Measured.
- Up to two more draws a chunk: far, and near within 15 m, built with the trees' near meshes'
  budget (`TerrainStream.heavy_meshes_per_frame`, before this `near_trees_per_frame`).
- The trees' own tris are the same. The needles' level of detail now fades from each
  piece's own near distance (`showRange.y` in the prop shader), at no cost.
- 9–27 KB a plant kept in memory while its chunk is loaded. Measured.
- Not measured: frame rate on a real GPU.

### 2026-12-24: full pine needles are a choice, and old needles

- Up close a tuft now grows from 3 to 6 needles by default (`tree_mesh.near_needles`). The last
  step, to 9 (`full_needles`), is the menu's "Full pine needles" (N), off at first.
- Pines keep a third year of needles (`years` 2 → 3 in flora.rs), so there are old ones to colour
  yellow and red: about 7% more tufts.
- Near tris, default / full needles: fixture chunk 9,487 / 11,371; the fullest of the 19 chunks
  round the spawn point 60,317 / 77,141. The 19 chunks: 367,793 by default if all were near.
  Far: fixture chunk 3,915 → 4,050, the 19 chunks 188,935 → 190,474. Measured.
- CPU: building that fullest chunk's near mesh takes 6.3 ms natively, 7.8 with full needles.
  Measured. At most one chunk's a frame (`TerrainStream.near_trees_per_frame`), nearest first,
  so neither walking into thick woods nor the toggle builds several at once.

### 2026-12-24: pines have needles

- A pine's needle card was one wide wedge and read as a leaf. It is now a tuft of slivers
  pointed at both ends, 1 tri each: 3 from afar (`tree_mesh.far_needles`), and up close as many
  as 9 (`near_needles`) that the prop shader grows in one after the other from 30 m to 10 m,
  narrowing all of them alike, so a tuft covers as much and a needle is as wide on screen all
  the way. At 30 m the near mesh's needles are the far mesh's: no pop.
- Fixture chunk, 3 trees: 2,749 → 3,915 tris far, 6,302 → 10,966 near. The 19 chunks round
  the spawn point, 114 trees of which 45 pines: 151,566 → 188,935 far, and 275,827 → 424,952 if
  all were near. The fullest of them: 18,116 → 23,967 far, 33,171 → 75,068 near. Same draw
  calls, same bytes a vertex. Measured.
- CPU: building that fullest chunk's near mesh, in one frame, takes 8.5 ms natively, up from 3.2.
  On the web, 24 s of auto-walk from the spawn point (which ends at a trunk) in headless
  Chromium: 0.4 ms a frame in the middle as before, 14.7 to 17.6 ms in the worst one over two
  runs, against 16.0. Not measured: the web in thick pine woods, and GPU time.

### 2026-12-23: props dissolve at the fog's end

- Over the last `PropMesh.dissolve_distance` (15 m) before 110 m a prop dissolves dot by dot. A
  tall tree stands over the horizon, where the sky is darker than the fog, and used to pop.
- 0 tris and no more draws. All props' pixels run a dither test, and the shader now uses
  `discard`, which can cost some GPUs their early depth writes. GPU time not measured. On the
  web, 30 s of walking in headless Chromium at 60 fps: no frame missed. Measured.

### 2026-12-23: woods and open ground

- Trees stand in woods about 220 m wide, clumped within them, with open ground and a few lone
  trees between, where they were spread evenly before. Wide hex tops may grow one too, seldom.
- About a fifth more trees in all: 1,997 → 2,381 places on 631 chunks. They are far less
  even: 150 of those chunks have none, the fullest has 16 (it was 7).
- Fixture chunk: 5 → 3 trees, 8,275 → 2,749 tris far, 13,662 → 6,302 near. The 19 chunks round
  the spawn point: 65 → 114 trees, 78,007 → 151,566 far. The most on three simulated walks of
  a minute each through thick woods: 155 trees loaded, 214,913 tris far, and 92,760 more near.
  Measured.
- CPU: the same per seed. On the web, 24 s of walking in headless Chromium at 60 fps: 8.2 ms
  in the worst frame, none missed. Measured.

### 2026-12-23: far trees, and foliage that faces the eye

- Needles and leaves are cards the shader turns to the eye: 1 tri a needle and 2 a leaf, near
  and far, against 4. They look fuller for it, and each has a tone of its own.
- New far level, past `tree_mesh.near_distance` (30 m): the thin branches go, every needle and
  leaf stays. Picked on 6 trees a species, 6 sides each, shot by flora's client at 125 to 260
  px: the outline overlaps the whole tree's by 98% or more. Keeping one card in 2 and widening
  it saves more but overlaps by 84% only, one in 3 by 79%, so no cards are thinned.
- Fixture chunk, 5 trees: 18,255 → 8,275 tris far, 13,662 near. The 19 chunks round the spawn
  point, 65 trees: 217,550 → 78,007 far, and 150,677 if all were near. One more draw call for
  a chunk near the eye. Measured. In the game, full and far trees differ in 0.25% of the
  pixels of the view from the spawn point.
- CPU: as before, 0.18 ms a seed and 0.9 at most. On the web, 24 s of walking in headless
  Chromium at 60 fps: 6.6 ms in the worst frame, none missed. Measured.

### 2026-12-23: trees that look like trees

- Both species were stout, short and bare, like cacti. Their fields now come from habits, each
  a range per field: a whorled, a Norse and an old pine; a round and a forked broadleaf. They
  were picked from sheets of random trees shot by flora's client at 1024 px a view. Trees are
  24 to 46 trunk radii tall (8 to 11 before), the trunk follows from the height, and seeds that
  grow lopsided, bare or stumpy trees are refused.
- Fixture chunk: still 5 trees, 7,802 → 18,255 tris. The 19 chunks round the spawn point:
  62 → 65 trees, 99,298 → 217,550 tris. Still one draw call a chunk. Measured. A far level of
  detail is next.
- CPU: 0.18 ms a seed natively, ground fit included, 0.8 ms at most, 3 seeds a cell on average.
  On the web, 24 s of walking in headless Chromium at 60 fps: 7.2 ms in the worst frame, none
  missed. Measured.

### 2026-12-23: a tree of its own on every cell

- No more library: each cell's tree is grown for it (`fl_tree`), 5 generations as before.
  Pines droop far less (`world.gravity` 0.9 → 0.2), so more of them fit, and the old limits
  on height and crown (10 or 11 trunk radii tall, 6.5 wide) give way to `trees.max_crown`.
  Trees are up to about 21 m tall now, and some are fuller.
- Fixture chunk: still 5 trees, 6,526 → 7,802 tris. The 19 chunks round the spawn point:
  62 trees, 83,871 → 99,298 tris. Still one mesh and one draw call a chunk. Measured.
- CPU: 0.18 ms a seed natively, ground fit included, 0.6 ms at most; most cells take 1 or 2
  seeds. On the web, 24 s of walking in headless Chromium at 60 fps: 0.1 ms a frame in the
  middle, 6 ms in the worst one, no frame missed. Measured.

### 2026-12-23: flora-core's leaner wood

- flora-core 71e3513 → 29e1517: one tube per axis instead of one per branch, no spare rings,
  pointed tips, 3-sided twigs. The same 12 seeds; foliage is unchanged, and is now the
  larger part of a pine. Fixture chunk, 5 trees: 11,836 → 6,526 tris. The whole library:
  30,324 → 18,322. The 19 chunks round the spawn point: 63 trees, 83,871 tris. Measured.

### 2026-12-23: the trunk's margin is a fraction

- `trees.trunk_margin`: 0.15 m → 0.2 of the hex top's radius, so trunks (and the trees,
  which scale with them) are up to about 12% smaller on the widest tops. Fixture chunk
  unchanged at 5 trees and 11,836 tris. Measured.

### 2026-12-22: trees

- New: trees grown by flora-core, 12 shapes made at startup, baked per chunk into one mesh
  at one level of detail. Fixture chunk: 5 trees, 11,836 tris, 1 draw call. Measured. That
  is about what its far stones cost, and it's drawn all the way to the fog. The 19 chunks
  round the spawn point hold 62 trees, about 147,000 tris (estimated from the fixture's
  average).
- Placing a chunk's trees takes about 0.6 ms of CPU natively, and all its props 2.4 to
  3.4 ms (measured, ReleaseFast), one chunk a frame. Not measured on the web.

### 2026-12-22: a second look for the focus outline, the sticker border

- O switches the outline of the prop in focus between the inverted hull (as below)
  and a flat border round its silhouette (`core.Sticker`, the default): one filled convex polygon
  for a stone, two for a shroom, about 15 to 25 tris each, then the prop drawn once more
  over them (28, 48 or 96 tris). 2 draw calls while a prop is in focus, none otherwise. The
  polygon is worked out on the CPU every frame. Tri counts of the polygons are estimated.

### 2026-12-22: outline round the prop in focus

- The stone or shroom the aim ray meets first, within reach, is drawn once more as an
  inverted hull (`core.Hull`): 32 tris for a stone (28 near + a floor of 4), 96 for a youth
  or older shroom, 48 for an infant. At most one prop, so at most 96 tris and 1 draw call a
  frame, none with nothing in focus. Counted by the unit tests. The mesh is uploaded when
  the focus moves, not every frame. Nothing changes on the fixture chunk's own counts.

### 2026-12-21: one slow dig arrow, on the face

- The dig arrows moved from the gap quads onto the dug cell's face, in the tris bordering
  those quads: one `>` per target instead of a belt of 3, one run every 1.1 s, faded in
  and out, a thin middle with the aligned glow in a wide dark outline. No change in tris, vertices or draw calls. The loop's circle now holds the face
  alone, not the quads, so it runs on fewer fragments. Estimated.

### 2026-12-21: fewer small stones and infant shrooms

- Stones: `stones.Settings.min_reach` 0.08 → 0.12 m, `small_bias` 2 → 1.5, `max_cover`
  0.06 → 0.045. Fixture 1,103 → 595 stones (far 17,648 → 9,520 tris, near 30,884 →
  16,660). Those under 0.2 m reach go from 806 to 307; the bigger ones stay (297 → 288).
- Infants: `shrooms.Settings.max_cover` 0.015 → 0.0075, `small_bias` 1.5 → 1. Fixture 468 →
  270 (22,464 → 12,960 tris). Youth, adults and ancients are unchanged.
- Measured. Over 64 noise seeds on the fixture's terrain the averages go from 1,153 to 617
  stones and from 655 to 363 infants.
- Cover alone is a weak knob: a part in a patch gets at least one prop if one fits, so
  halving `max_cover` alone took only about a third away.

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
