# A tree of its own on every hex, grown as you walk

**Goal:** no fixed library. Each tree is grown for its cell while you move, with its own generations, height and trunk width. Far trees stay cheap but look as full as near ones, checked with snapshots. All of it goes into PR #66.

**Status, 2026-12-23: built, all in PR #66.** The plan below is kept as it was written; the code and
`docs/tune-log.md` hold the current numbers.

## What turned out differently
- **Look (steps 1, 2 and 7):** the call is `fl_tree(species, seed)`. The seed picks one of its species' habits, with
  proportions drawn from ranges chosen by eye with flora's client, in place of 4–7 generations. Seeds
  that don't look like a tree are refused. Droop (`gravity`) is 0.1–0.3 by habit.
- **Size (5, 6):** trunks take 25–80% of the hex top's radius, and trees are 8–28 m tall.
- **Far trees (13–15):** no needles or leaves are dropped: with half of them gone, the outline overlapped the
  full tree's by only 84%. The thin branches they hide go instead, past 30 m, which keeps 98%.
- **Budget (14):** more trees and fuller ones cost more than the old ones did: 151,566 far tris in the 19 chunks
  round the spawn point, against 99,298.

## Side note: big trees on wide hexes
The thinnest trunk a tree may have is a share of its hex top (`trees.min_trunk`), so a wide top forces a
thick trunk, and with it a taller tree than the cell drew. Measured on 2026-12-23, this set the size of 132 of
265 trees on tops over 1.6 m, and of 33 of 189 on smaller ones. It goes against step 10's slim trees on
wide hexes, but is **kept for now**. The way to change it: a thinnest trunk in metres, still within what the
top holds. That gives more low, slim trees, changes which seeds fit, and needs the tris measured again.

## What I measured
- **Growing is quick:** at most 0.8 ms natively for a full tree (7 generations, 3× needles), median 0.4 ms, and 0.1 ms for one like today's. Not measured: the web, and our own ground-fit test on top.
- **Crowns grow with height:** a thinner trunk makes a tree taller, not narrower. A crown may reach 16 m (the limit of the ground data we hold), so a tall tree needs a narrow seed.
- **Droop was the problem:** our pine never set flora's `world.gravity`, so it got the conifer default, 0.9. Natural conifers go from 0.2. Medium pines (6 generations) on the fixture chunk, tested against a simplified copy of our ground rule:

| `world.gravity` | branch length heading down | seeds narrow enough for 30 m / 35 m | 8 m pines that fit within 12 seeds |
|---|---|---|---|
| 0.9 (now) | 45% | 33% / 12% | 30% |
| 0.4 | 12% | 40% / 15% | 100% |
| 0.2 | 3% | 54% / 29% | 100% |

- **Broadleaf:** only 3% heads down today, so it stays as it is.

## Growing
1. **One call per tree:** `fl_tree(species, generations, slenderness, foliage, seed)` replaces `fl_trees` and the 12 shapes. All of it is drawn from the cell's seed, so a reload or a neighbouring chunk gets the same tree.
2. **Straighter pines:** `world.gravity` 0.2 for the pine.
3. **Tree queue, no thread:** walking queues the trees of coming chunks, nearest first. Two seeds are tried per frame, the same on web and native. Each is tested against the ground in 6 turns, with up to 24 seeds tried; if none fits, the cell stays bare. Finished trees are kept by cell while a loaded chunk needs them.
4. **Order kept:** a chunk gets its stones and shrooms once its trees, and those reaching in from next door, are done. Trees near the spawn point are ready before the first frame.

## Variety
5. **Trunk:** the 20% margin becomes a minimum. The trunk takes 35–100% of the room inside it, most often a middling share.
6. **Height:** rolled per cell, mostly 6–15 m, with a long tail of rare trees of 25–35 m. Slenderness follows from height and trunk, at most 30 trunk radii; a trunk too thin for its height gets a lower tree.
7. **Generations:** 4 to 7, and 5 is still common. Needles × 3 and leaves × 2 on the fuller ones.

## Placement
8. **Two species until biomes:** the pine and the broadleaf. The higher the ground, the better the odds of a pine.
9. **Fixed spacing:** 2 cells kept clear between different species, whatever their size. Trees of the same species may stand on neighbouring cells. The higher roll wins, so chunks still agree.
10. **Hex size sets the odds, not a cutoff:** small hexes often grow a tree, wide ones seldom. As trunks can now be thinner, a wide hex may also carry a slim tree. Its cell still can't be dug.
11. **Softer groves:** wide forests (220 m) times small clumps (25 m), faded edges, some lone trees. I'll draw a tree map with chunk borders first, to see what makes the pattern show.

## Far trees
12. **Shader:** needles and leaves become cards that turn to the camera, as in flora's client. That takes 2 tris each instead of 4, near and far.
13. **Far mesh:** the same tree with its smallest twigs gone and 1 card in N kept, each drawn wider by the shader.
14. **Budget:** a full 7-generation pine is about 5,300–5,900 tris near, against 720–2,102 a tree today. A chunk's far trees should cost no more than its trees do now (7,802 tris on the fixture chunk). `world.prune` 0.3 is a spare knob: it bares the lower trunk and saves about 40% of a pine's tris.
15. **Snapshots decide N, the width and the switch distance** (30, 45 or 60 m): flora's client photographs each tree from 24 sides, full and thinned, at the size it has on screen at that distance. I pick the cheapest setting within 5% on covered area, with outline overlap of 90% or more and no colour shift you'd notice. The client needs a small option for thinning and widening cards.
16. **Check in the game:** the same view just before and after the switch, with fog and our colours.

## Order and checks
17. Steps 1–4 first, then 5–11, then 12–16. Each part is pushed to #66 once its tests and both builds pass, and the PR text follows.
18. Tests: same cell, same tree; neighbours agree in any load order; everything clears the ground; digs change no tree. Measure frame times while walking, native and web, and the tris.
19. Log the costs in `docs/tune-log.md`.

## Later
- **A real thread:** the web needs page headers that GitHub Pages can't send. Look at it again if one tree per frame turns out too slow.
- **Biomes** take over which species grows where.
- **flora's client:** the thinning option is in another repo, so it needs a small PR of its own there.
