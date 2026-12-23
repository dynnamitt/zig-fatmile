//! The game's trees, grown by flora-core one at a time as the player walks:
//! `src/core/trees.zig` picks what each cell's tree is grown from, and
//! `src/core/TreeShape.zig` reads it in place. flora does the growing; this
//! file only holds the species the game chose and encodes the result. The
//! same choices give the same tree on every platform (flora has its own
//! maths), so the game's tests read copies (`src/core/testdata/trees.bin`).
//!
//! Lengths are in trunk radii: a tree is scaled to the cell it stands in.
//!
//! | part | layout (little-endian) |
//! |---|---|
//! | header (28 B) | `"FLTR"`, `u32 3`, `u32 species`, `u32 n_vertices`, `u32 n_tris`, `u32 n_trunk_tris`, `f32 fork` |
//! | | `fork` is how high the bare trunk goes up over its foot |
//! | vertices | `n_vertices × 3 f32`, Y up, the trunk's foot at the origin |
//! | tris | `n_tris × {u16 a, u16 b, u16 c, u16 part}`, counter-clockwise from outside; the trunk's first, one tube from the ground through the forks to its tip; `part` is flora's `Part` (0 wood; 2 needle, 3 leaf, 4 bud: flat kites, to be drawn from both sides) |

use flora_core::growth::{Node, Tree, grow};
use flora_core::maths::random::Mulberry32;
use flora_core::mesh::{Mesh, card::Card, tree::of_tree};
use flora_core::species::fields::{SparseForm, SparseNoise, SparseWorld};
use flora_core::species::{Resolved, load};
use std::ops::RangeInclusive;
use std::sync::LazyLock;

const MAGIC: &[u8; 4] = b"FLTR";
const VERSION: u32 = 3;

/// The even range a seed draws a field from.
type Span = [f64; 2];

/// One way a species grows. The seed draws each tree's proportions from it,
/// so no two are alike and all of them look like trees.
struct Habit {
    /// flora's species JSON: what all its trees share.
    form: &'static str,
    /// The trunk's radius: thinner is taller, in trunk radii.
    base_r: Span,
    /// How far side branches lean from their parent, in degrees.
    angle: Span,
    /// A side branch's length, and the leader's next one, over their parent's.
    len_side: Span,
    len_lead: Span,
    gravity: Span,
    light: Span,
    /// How much of the shaded, lower crown is gone.
    prune: Span,
}

/// A species the game grows.
struct Kind {
    /// Each as likely as the next.
    habits: &'static [Habit],
    /// How many times wider than flora's its needles or leaves are: few
    /// stand in for thousands.
    widen: f32,
    /// Farthest a crown may reach, over the tree's height.
    max_reach: f32,
}

/// How far a branch strays, in degrees, and how much its length does.
const JITTER: Span = [6.0, 11.0];
const LEN_NOISE: Span = [0.12, 0.2];

/// The species, in the order of `core.TreeShape.Species`. Their proportions
/// were picked from sheets of random trees shot by flora's client.
const KINDS: [Kind; 2] = [
    Kind {
        habits: &[
            // A young pine: whorls of level branches, shorter towards the top.
            Habit {
                form: r#"{"class":"conifer",
                    "form":{"depth":9,"kids":4,"trunkLen":10,"minR":0.2,"deflect":0,"radSide":0.34},
                    "noise":{"death":0.08,"wobble":0.05},
                    "foliage":{"density":1,"years":2,"fascicle":1,"len":7,"spread":55,"buds":false}}"#,
                base_r: [1.7, 2.2],
                angle: [70.0, 82.0],
                len_side: [0.54, 0.62],
                len_lead: [0.91, 0.93],
                gravity: [0.15, 0.3],
                light: [0.4, 0.6],
                prune: [0.18, 0.28],
            },
            // The Norse pine: a bare stem under a dense crown.
            Habit {
                form: r#"{"class":"conifer",
                    "form":{"depth":9,"kids":4,"trunkLen":10,"minR":0.18,"deflect":0,"radSide":0.34},
                    "noise":{"death":0.08,"wobble":0.05},
                    "foliage":{"density":1,"years":2,"fascicle":1,"len":7,"spread":55,"buds":false}}"#,
                base_r: [1.6, 2.1],
                angle: [58.0, 72.0],
                len_side: [0.66, 0.74],
                len_lead: [0.89, 0.91],
                gravity: [0.1, 0.25],
                light: [0.5, 0.8],
                prune: [0.28, 0.36],
            },
            // An old pine: fewer, heavier branches.
            Habit {
                form: r#"{"class":"conifer",
                    "form":{"depth":9,"kids":3,"trunkLen":10,"minR":0.18,"deflect":0,"radSide":0.45},
                    "noise":{"death":0.08,"wobble":0.05},
                    "foliage":{"density":1,"years":2,"fascicle":1,"len":7,"spread":55,"buds":false}}"#,
                base_r: [1.8, 2.3],
                angle: [55.0, 72.0],
                len_side: [0.7, 0.78],
                len_lead: [0.87, 0.9],
                gravity: [0.1, 0.25],
                light: [0.6, 0.9],
                prune: [0.24, 0.34],
            },
        ],
        widen: 28.0,
        max_reach: 0.5,
    },
    Kind {
        habits: &[
            // A round crown on three limbs.
            Habit {
                form: r#"{"class":"broadleaf",
                    "form":{"depth":6,"kids":3,"trunkLen":14,"minR":0.3,"deflect":0,"radSide":0.52},
                    "noise":{"death":0.1,"wobble":0.08},
                    "foliage":{"perTip":9,"size":5}}"#,
                base_r: [1.8, 2.4],
                angle: [32.0, 42.0],
                len_side: [0.7, 0.78],
                len_lead: [0.79, 0.84],
                gravity: [0.1, 0.25],
                light: [0.4, 0.6],
                prune: [0.0, 0.1],
            },
            // A trunk that forks in two, again and again.
            Habit {
                form: r#"{"class":"broadleaf",
                    "form":{"depth":8,"kids":2,"trunkLen":14,"minR":0.27,"radSide":0.63,"deflect":0.35},
                    "noise":{"death":0.08,"wobble":0.08},
                    "foliage":{"perTip":9,"size":5}}"#,
                base_r: [1.8, 2.3],
                angle: [34.0, 44.0],
                len_side: [0.74, 0.8],
                len_lead: [0.79, 0.84],
                gravity: [0.1, 0.25],
                light: [0.4, 0.7],
                prune: [0.0, 0.1],
            },
        ],
        widen: 1.5,
        max_reach: 0.7,
    },
];
/// `KINDS`' habits as flora reads them.
static FORMS: LazyLock<Vec<Vec<Resolved>>> = LazyLock::new(|| {
    let read = |habit: &Habit| load(habit.form).unwrap_or_else(|e| panic!("a game species: {e}"));
    let all = |kind: &Kind| kind.habits.iter().map(read).collect();
    KINDS.iter().map(all).collect()
});

/// What a tree must be to look like one (`Grown::looks_natural`); a seed that
/// grows anything else gives no tree. Its height, in trunk radii:
const HEIGHT: RangeInclusive<f32> = 22.0..=48.0;
/// Its fewest needles or leaves.
const MIN_CARDS: usize = 200;
/// How far up its lowest foliage hangs, over its height.
const BARE: RangeInclusive<f32> = 0.12..=0.58;
/// How far beside its foot its foliage may balance, over its height.
const MAX_OFFSET: f32 = 0.1;

/// One grown tree, scaled to a trunk radius of 1.
struct Grown {
    mesh: Mesh,
    trunk_tris: usize,
    /// How high its bare trunk goes (`bare_trunk`).
    fork: f32,
}

/// The species as flora grows it for `seed`: a habit, and its proportions.
fn drawn(species: u32, seed: u32) -> Resolved {
    let kind = &KINDS[species as usize];
    let mut draws = Mulberry32::new(seed);
    let pick = (draws.draw() * kind.habits.len() as f64) as usize;
    let habit = &kind.habits[pick];
    let base = FORMS[species as usize][pick].clone();
    let mut within = |[lo, hi]: Span| Some(lo + (hi - lo) * draws.draw());
    let form = SparseForm {
        base_r: within(habit.base_r),
        angle: within(habit.angle),
        len_side: within(habit.len_side),
        len_lead: within(habit.len_lead),
        ..Default::default()
    };
    let world = SparseWorld {
        gravity: within(habit.gravity),
        light: within(habit.light),
        prune: within(habit.prune),
    };
    let noise = SparseNoise {
        jitter: within(JITTER),
        len_noise: within(LEN_NOISE),
        ..Default::default()
    };
    let refused = |errors: Vec<String>| -> ! { panic!("a game species: {}", errors.join(" ")) };
    Resolved {
        seed,
        form: base.form.with(&form).unwrap_or_else(|e| refused(e)),
        world: base.world.with(&world).unwrap_or_else(|e| refused(e)),
        noise: base.noise.with(&noise).unwrap_or_else(|e| refused(e)),
        ..base
    }
}

/// The tree of `seed`, or `None` if it doesn't look like one, or has more
/// vertices than an index holds.
fn grown(species: u32, seed: u32) -> Option<Grown> {
    let kind = &KINDS[species as usize];
    let form = drawn(species, seed);
    let tree = grow(&form);
    let scale = 1.0 / form.form.base_r as f32;
    let whole = wider(of_tree(&tree, &form), kind.widen);
    // Without the stubs that shade left: small tris that nobody misses, and
    // the lowest would keep a tree off a slope.
    let mut wood = tubes(&whole)
        .into_iter()
        .zip(tree.axes())
        .filter(|(_, axis)| !axis[0].stub)
        .map(|(tube, _)| tube)
        .peekable();
    let trunk_tris = wood.peek().map_or(0, Mesh::triangle_count);
    let mesh = Mesh {
        cards: whole.cards,
        ..Mesh::concat(wood)
    };
    if !looks_natural(&mesh, scale, kind.max_reach) {
        return None;
    }
    let mesh = mesh.with_flat_cards();
    (mesh.positions.len() <= usize::from(u16::MAX) + 1).then(|| Grown {
        trunk_tris,
        fork: bare_trunk(&tree, form.form.base_r) as f32 * scale,
        mesh: Mesh {
            positions: mesh
                .positions
                .iter()
                .map(|p| p.map(|v| v * scale))
                .collect(),
            ..mesh
        },
    })
}

/// How high the trunk goes over its foot before a living branch leaves it, or
/// before it leans off by more than its own radius: what stops a walker.
fn bare_trunk(tree: &Tree, base_r: f64) -> f64 {
    let trunk = tree.axes().next().expect("a tree has a trunk");
    let branches = |node: &Node| tree.kids(node).iter().any(|kid| !kid.leads && !kid.stub);
    let forks = trunk.iter().position(|n| branches(n)).unwrap_or(0);
    trunk[..=forks]
        .iter()
        .map(|node| node.end().position)
        .take_while(|p| p.x.hypot(p.z) <= base_r)
        .last()
        .unwrap_or(trunk[0].end().position)
        .y
}

/// Whether a tree has a natural height for its trunk, and a full crown that
/// starts clear of the ground, balances over its foot and isn't too wide.
///
/// - `mesh`: the tree, its foliage still cards.
/// - `scale`: one over its trunk's radius.
/// - `max_reach`: its `Kind`'s.
fn looks_natural(mesh: &Mesh, scale: f32, max_reach: f32) -> bool {
    let cards = &mesh.cards;
    if cards.len() < MIN_CARDS {
        return false;
    }
    let points = || {
        let tips = cards.iter().map(|c| c.tip);
        mesh.positions.iter().copied().chain(tips)
    };
    let height = points().map(|p| p[1]).fold(0.0, f32::max);
    let reach = points().map(|p| p[0].hypot(p[2])).fold(0.0, f32::max);
    let lowest = cards
        .iter()
        .flat_map(|c| [c.base[1], c.tip[1]])
        .fold(height, f32::min);
    let middle = |axis: usize| cards.iter().map(|c| c.base[axis]).sum::<f32>() / cards.len() as f32;
    HEIGHT.contains(&(height * scale))
        && reach <= max_reach * height
        && BARE.contains(&(lowest / height))
        && middle(0).hypot(middle(2)) <= MAX_OFFSET * height
}

/// The tubes of flora's wood, one per axis of its tree and in that order.
/// flora lists each ring by ring, so the next one starts at the first tri with
/// only new corners; a flat end's cap does too, but on its tube's last ring.
fn tubes(wood: &Mesh) -> Vec<Mesh> {
    let tris = wood.indices.as_chunks::<3>().0;
    // Each tube's first vertex and first tri.
    let (starts, _) = tris.iter().zip(0..).fold(
        (vec![], 0),
        |(mut starts, seen): (Vec<(usize, usize)>, usize), (tri, at)| {
            let corners = tri.map(|i| i as usize);
            let new = |&(first, _): &(usize, usize)| {
                corners.iter().all(|&i| i >= seen)
                    && !wood.positions[first..seen].contains(&wood.positions[seen])
            };
            if starts.last().is_none_or(new) {
                starts.push((seen, at));
            }
            let seen = corners.into_iter().fold(seen, |most, i| most.max(i + 1));
            (starts, seen)
        },
    );
    let ends = starts.iter().copied().skip(1);
    starts
        .iter()
        .zip(ends.chain([(wood.positions.len(), tris.len())]))
        .map(|(&(from, first), (to, last))| Mesh {
            positions: wood.positions[from..to].to_vec(),
            normals: wood.normals[from..to].to_vec(),
            parts: wood.parts[from..to].to_vec(),
            indices: tris[first..last]
                .iter()
                .flatten()
                .map(|i| i - from as u32)
                .collect(),
            cards: vec![],
        })
        .collect()
}

/// `mesh` with its needles and leaves `times` as wide.
fn wider(mesh: Mesh, times: f32) -> Mesh {
    let widen = |card: Card| Card {
        width: card.width * times,
        ..card
    };
    Mesh {
        cards: mesh.cards.into_iter().map(widen).collect(),
        ..mesh
    }
}

/// One tree's bytes (format in the module docs).
fn encode(species: u32, tree: &Grown) -> Vec<u8> {
    let mesh = &tree.mesh;
    let index = |i: u32| u16::try_from(i).expect("`grow` refuses more vertices");
    let counts = [
        VERSION,
        species,
        mesh.positions.len() as u32,
        mesh.triangle_count() as u32,
        tree.trunk_tris as u32,
    ];
    let head = counts.into_iter().flat_map(u32::to_le_bytes);
    let vertices = mesh
        .positions
        .iter()
        .flatten()
        .flat_map(|v| v.to_le_bytes());
    let tris = mesh.indices.chunks_exact(3).flat_map(|t| {
        let part = mesh.parts[t[0] as usize] as u16;
        [index(t[0]), index(t[1]), index(t[2]), part]
            .into_iter()
            .flat_map(u16::to_le_bytes)
    });
    MAGIC
        .iter()
        .copied()
        .chain(head)
        .chain(tree.fork.to_le_bytes())
        .chain(vertices)
        .chain(tris)
        .collect()
}

/// Grows one tree for the game (format in the module docs); free it with
/// `gen_free`.
///
/// @param species {u32} — its place in `KINDS`.
/// @param seed {u32} — which tree of that species: its habit, proportions and
///   every branch.
/// @param out_len {*mut usize} — receives the byte count, 0 with null.
/// @returns {*mut u8} the bytes, or null if this seed's tree doesn't look
///   like one: try another. A species there isn't stops the game.
///
/// # Safety
/// `out_len` must be valid for a write.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fl_tree(species: u32, seed: u32, out_len: *mut usize) -> *mut u8 {
    let bytes = grown(species, seed).map_or_else(Vec::new, |tree| encode(species, &tree));
    unsafe { crate::hand_over(bytes, out_len) }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Trees per species in the fixture.
    const PER_KIND: usize = 6;

    /// A species' first seeds that grow.
    fn firsts(species: u32) -> impl Iterator<Item = Grown> {
        (1..)
            .filter_map(move |seed| grown(species, seed))
            .take(PER_KIND)
    }

    fn species() -> std::ops::Range<u32> {
        0..KINDS.len() as u32
    }

    #[test]
    fn every_species_stands_on_a_level_hexagon() {
        species().flat_map(firsts).for_each(|t| {
            // The trunk's foot is a hexagon of radius 1, level on the ground.
            let foot = &t.mesh.positions[..6];
            assert!(foot.iter().all(|p| p[1] == 0.0));
            assert!(foot.iter().all(|p| (p[0].hypot(p[2]) - 1.0).abs() < 1e-5));
            assert!((foot[0][2].abs()) < 1e-5, "a corner on +X, as the cells'");
        });
    }

    #[test]
    fn the_same_seed_grows_the_same_bytes() {
        species().for_each(|s| {
            let bytes = || encode(s, &firsts(s).next().unwrap());
            assert_eq!(bytes(), bytes());
        });
    }

    /// Every habit's every corner of its ranges is one flora takes, and at
    /// least two seeds in five look like a tree.
    #[test]
    fn the_habits_grow_trees() {
        species().for_each(|s| {
            let n_habits = KINDS[s as usize].habits.len();
            let habit = |seed| (Mulberry32::new(seed).draw() * n_habits as f64) as usize;
            (0..n_habits).for_each(|h| {
                let seeds = || (1..=600).filter(move |&seed| habit(seed) == h);
                let trees: Vec<Grown> = seeds().filter_map(|seed| grown(s, seed)).collect();
                assert!(
                    trees.len() * 5 > seeds().count() * 2,
                    "{s} {h}: {}",
                    trees.len()
                );
                trees.iter().for_each(|t| {
                    let height = t.mesh.positions.iter().map(|p| p[1]).fold(0.0, f32::max);
                    // Cards are widened after the check, so a hair over it.
                    assert!((20.0..50.0).contains(&height), "{height}");
                    assert!(t.fork > 2.0 && t.fork < 0.7 * height, "{}", t.fork);
                    assert!(t.mesh.triangle_count() < 8000, "low-poly");
                });
            });
        });
    }

    #[test]
    fn the_tubes_are_the_axes_and_the_stubs_go() {
        species().for_each(|s| {
            (1..=40).for_each(|seed| {
                let form = drawn(s, seed);
                let tree = grow(&form);
                let whole = of_tree(&tree, &form);
                let tubes = tubes(&whole);
                assert_eq!(tubes.len(), tree.axes().count());
                // Each starts round its axis: a hexagon's corners lie 2/√3 radii out.
                tubes.iter().zip(tree.axes()).for_each(|(tube, axis)| {
                    let start = axis[0].joints[0].position;
                    let near = |p: &[f32; 3]| {
                        let off = [
                            p[0] - start.x as f32,
                            p[1] - start.y as f32,
                            p[2] - start.z as f32,
                        ];
                        off.iter().map(|v| v * v).sum::<f32>().sqrt()
                            < 1.16 * axis[0].start_radius as f32
                    };
                    assert!(near(&tube.positions[0]));
                });
                let joined = Mesh::concat(tubes);
                assert_eq!(
                    (joined.positions, joined.indices),
                    (whole.positions, whole.indices)
                );
            });
        });
    }

    /// The fixture is each species' firsts, each tree's byte count (`u32`)
    /// before its bytes.
    #[test]
    fn trees_fixture_is_current() {
        let bytes: Vec<u8> = species()
            .flat_map(|s| firsts(s).map(move |t| encode(s, &t)))
            .flat_map(|t| [&(t.len() as u32).to_le_bytes()[..], &t].concat())
            .collect();
        crate::tests::fixture_holds("trees.bin", &bytes);
    }
}
