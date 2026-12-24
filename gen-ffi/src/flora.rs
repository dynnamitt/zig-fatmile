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
//! | header (44 B) | `"FLTR"`, `u32 4`, `u32 species`, `f32 bare`, `u32 n_trunk_tris`, then `u32 n_vertices`, `u32 n_tris` of the near wood and of the far, `u32 n_cards`, `u32 0` |
//! | | `bare` is how high the bare trunk goes up over its foot |
//! | near wood | `n_vertices × 3 f32`, Y up, the trunk's foot at the origin; `n_tris × 3 u16`, counter-clockwise from outside; the trunk's first, one tube from the ground through the forks to its tip |
//! | far wood | likewise, without the thin branches that foliage hides from afar (`Kind::far_twig`) |
//! | cards | `n_cards` needles, leaves or buds, 32 B each as flora's `Card` lays them out: `3 f32 base`, `3 f32 tip`, `f32 width`, `u8 part` (2 needle, 3 leaf, 4 bud), `u8 year`, `u8 shade`, `u8 fading`. The game's shader widens a leaf so it faces the camera; a needle is drawn as a tuft (`core.TreeShape.Card.tuft`) |

use flora_core::foliage::cards_of;
use flora_core::growth::{Node, Tree, grow};
use flora_core::maths::{random::Mulberry32, vector::Vec3};
use flora_core::mesh::{Mesh, card::Card, tree::of_tree};
use flora_core::species::fields::{Form, Noise, World};
use flora_core::species::{Foliage, Resolved, load};
use std::ops::RangeInclusive;
use std::sync::LazyLock;

const MAGIC: &[u8; 4] = b"FLTR";
const VERSION: u32 = 4;

/// The even range a seed draws a field from.
type Span = [f64; 2];

/// One way a species grows: what flora's fields are for it, or the ranges a
/// seed draws them from, so no two trees are alike and all look like trees.
struct Habit {
    /// How many times it forks, trunk to twig, and into how many.
    depth: u32,
    kids: u32,
    /// The thinnest branch, and a side branch's radius over its parent's.
    min_r: f64,
    rad_side: f64,
    /// How far the leader leans back from its side branches.
    deflect: f64,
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
    /// flora's species JSON: what all its trees share.
    form: &'static str,
    /// Each as likely as the next.
    habits: &'static [Habit],
    /// How many times wider than flora's its needles or leaves are: few
    /// stand in for thousands. A needle's is how wide the tuft gets that the
    /// game draws for it (`core.TreeShape.Card.tuft`).
    widen: f32,
    /// Farthest a crown may reach, over the tree's height.
    max_reach: f32,
    /// The thinnest branch of the far wood, over the trunk's radius. Picked
    /// with flora's client: from here up, at least 98% of a tree's outline is
    /// the same without the rest.
    far_twig: f64,
}

/// How far a branch strays, in degrees, and how much its length does.
const JITTER: Span = [6.0, 11.0];
const LEN_NOISE: Span = [0.12, 0.2];

/// The species, in the order of `core.TreeShape.Species`. Their proportions
/// were picked from sheets of random trees shot by flora's client.
const KINDS: [Kind; 2] = [
    Kind {
        form: r#"{"class":"conifer",
            "form":{"trunkLen":10},
            "noise":{"death":0.08,"wobble":0.05},
            "foliage":{"density":1,"years":2,"fascicle":1,"len":7,"spread":55,"buds":false}}"#,
        habits: &[
            // A young pine: whorls of level branches, shorter towards the top.
            Habit {
                depth: 9,
                kids: 4,
                min_r: 0.2,
                rad_side: 0.34,
                deflect: 0.0,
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
                depth: 9,
                kids: 4,
                min_r: 0.18,
                rad_side: 0.34,
                deflect: 0.0,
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
                depth: 9,
                kids: 3,
                min_r: 0.18,
                rad_side: 0.45,
                deflect: 0.0,
                base_r: [1.8, 2.3],
                angle: [55.0, 72.0],
                len_side: [0.7, 0.78],
                len_lead: [0.87, 0.9],
                gravity: [0.1, 0.25],
                light: [0.6, 0.9],
                prune: [0.24, 0.34],
            },
        ],
        widen: 45.0,
        max_reach: 0.5,
        far_twig: 0.3,
    },
    Kind {
        form: r#"{"class":"broadleaf",
            "form":{"trunkLen":14},
            "noise":{"death":0.09,"wobble":0.08},
            "foliage":{"perTip":9,"size":5}}"#,
        habits: &[
            // A round crown on three limbs.
            Habit {
                depth: 6,
                kids: 3,
                min_r: 0.3,
                rad_side: 0.52,
                deflect: 0.0,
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
                depth: 8,
                kids: 2,
                min_r: 0.27,
                rad_side: 0.63,
                deflect: 0.35,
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
        far_twig: 0.25,
    },
];
/// `KINDS`' forms as flora reads them.
static FORMS: LazyLock<Vec<Resolved>> = LazyLock::new(|| {
    let read = |kind: &Kind| load(kind.form).unwrap_or_else(|e| panic!("a game species: {e}"));
    KINDS.iter().map(read).collect()
});

/// What a tree must be to look like one (`looks_natural`); a seed that grows
/// anything else gives no tree. Its height, in trunk radii:
const HEIGHT: RangeInclusive<f64> = 22.0..=48.0;
/// Its fewest needles or leaves.
const MIN_CARDS: usize = 200;
/// How far up its lowest foliage hangs, over its height.
const BARE: RangeInclusive<f64> = 0.12..=0.58;
/// How far beside its foot its foliage may balance, over its height.
const MAX_OFFSET: f64 = 0.1;
/// How far the bare trunk may lean off its foot, in trunk radii: past it the
/// walker would meet a trunk where there is none (`core.Tree.blocker`).
const MAX_LEAN: f64 = 1.0;

/// One grown tree, scaled to a trunk radius of 1.
struct Grown {
    /// All its wood but the stubs, and its needles or leaves.
    near: Mesh,
    trunk_tris: usize,
    /// Its thick wood alone.
    far: Mesh,
    /// How high its bare trunk goes (`bare_trunk`).
    bare: f32,
}

/// The habit a seed grows in: its first draw.
fn habit_of(kind: &Kind, draws: &mut Mulberry32) -> &'static Habit {
    &kind.habits[(draws.draw() * kind.habits.len() as f64) as usize]
}

/// The species as flora grows it in `habit`.
///
/// - `within`: picks a value of each range, in the order written here.
fn formed(species: u32, habit: &Habit, seed: u32, mut within: impl FnMut(Span) -> f64) -> Resolved {
    let base = &FORMS[species as usize];
    Resolved {
        seed,
        form: Form {
            depth: habit.depth,
            kids: habit.kids,
            min_r: habit.min_r,
            rad_side: habit.rad_side,
            deflect: habit.deflect,
            base_r: within(habit.base_r),
            angle: within(habit.angle),
            len_side: within(habit.len_side),
            len_lead: within(habit.len_lead),
            ..base.form
        },
        world: World {
            gravity: within(habit.gravity),
            light: within(habit.light),
            prune: within(habit.prune),
        },
        noise: Noise {
            jitter: within(JITTER),
            len_noise: within(LEN_NOISE),
            ..base.noise
        },
        ..base.clone()
    }
}

/// The species as flora grows it for `seed`: a habit, and its proportions.
fn drawn(species: u32, seed: u32) -> Resolved {
    let mut draws = Mulberry32::new(seed);
    let habit = habit_of(&KINDS[species as usize], &mut draws);
    formed(species, habit, seed, |[lo, hi]| {
        lo + (hi - lo) * draws.draw()
    })
}

/// The tree of `seed`, or `None` if it doesn't look like one, or has more
/// vertices than an index holds.
fn grown(species: u32, seed: u32) -> Option<Grown> {
    let kind = &KINDS[species as usize];
    let form = drawn(species, seed);
    let mut tree = grow(&form);
    let cards = cards_of(&tree, &form);
    if !looks_natural(&tree, &cards, kind.max_reach) {
        return None;
    }
    let trunk_radius = tree.nodes[0].start_radius;
    let scale = 1.0 / trunk_radius as f32;
    let bare = bare_trunk(&tree) as f32 * scale;
    let bald = Resolved {
        foliage: Foliage::None,
        ..form
    };
    // The stubs that shade left are small tris that nobody misses, and the
    // lowest would keep a tree off a slope.
    leave_out(&mut tree, |node| node.stub);
    let near = Mesh {
        cards,
        ..of_tree(&tree, &bald)
    };
    leave_out(&mut tree, |node| {
        node.start_radius < kind.far_twig * trunk_radius
    });
    let far = of_tree(&tree, &bald);
    (near.positions.len() <= usize::from(u16::MAX) + 1).then(|| Grown {
        trunk_tris: first_tube(&near.indices),
        near: sized(near, scale, kind.widen),
        far: sized(far, scale, kind.widen),
        bare,
    })
}

/// Lets the side branches that `goes` picks get no tube of their own: flora
/// sweeps one along every axis, and a branch that leads its parent's on starts
/// none. One right after a dead leader carries its parent's tube on instead.
fn leave_out(tree: &mut Tree, goes: impl Fn(&Node) -> bool) {
    let gone = tree.nodes.iter_mut().filter(|node| goes(node));
    gone.for_each(|node| node.leads = true);
}

/// How high the trunk goes over its foot before a living branch leaves it, or
/// before it leans off by `MAX_LEAN`: what stops a walker.
fn bare_trunk(tree: &Tree) -> f64 {
    let trunk = tree.axes().next().expect("a tree has a trunk");
    let branches = |node: &Node| tree.kids(node).iter().any(|kid| !kid.leads && !kid.stub);
    let forks = trunk.iter().position(|n| branches(n)).unwrap_or(0);
    trunk[..=forks]
        .iter()
        .map(|node| node.end().position)
        .take_while(|p| p.x.hypot(p.z) <= MAX_LEAN * trunk[0].start_radius)
        .last()
        .unwrap_or(trunk[0].end().position)
        .y
}

/// Whether a tree has a natural height for its trunk, and a full crown that
/// starts clear of the ground, balances over its foot and isn't too wide.
/// Asked before any of it is meshed: nearly half the seeds end here.
///
/// - `max_reach`: its `Kind`'s.
fn looks_natural(tree: &Tree, cards: &[Card], max_reach: f32) -> bool {
    let points = || {
        let tips = cards.iter().map(|card| Vec3::from(card.tip));
        tree.joints().map(|joint| joint.position).chain(tips)
    };
    let height = points().map(|p| p.y).fold(0.0, f64::max);
    let reach = points().map(|p| p.x.hypot(p.z)).fold(0.0, f64::max);
    let lowest = cards
        .iter()
        .flat_map(|card| [card.base[1], card.tip[1]])
        .fold(f32::MAX, f32::min);
    let middle = |axis: usize| {
        let bases = cards.iter().map(|card| f64::from(card.base[axis]));
        bases.sum::<f64>() / cards.len() as f64
    };
    cards.len() >= MIN_CARDS
        && HEIGHT.contains(&(height / tree.nodes[0].start_radius))
        && reach <= f64::from(max_reach) * height
        && BARE.contains(&(f64::from(lowest) / height))
        && middle(0).hypot(middle(2)) <= MAX_OFFSET * height
}

/// How many tris the first tube of flora's wood has: flora lists each tube
/// ring by ring, so the next one starts at the first tri with only new corners.
fn first_tube(indices: &[u32]) -> usize {
    indices
        .chunks_exact(3)
        .scan(0, |seen, tri| {
            let joined = tri.iter().any(|i| i <= seen);
            *seen = tri.iter().fold(*seen, |most, &i| most.max(i));
            joined.then_some(())
        })
        .count()
}

/// `mesh` times `scale`, its needles and leaves `widen` times as wide on top.
fn sized(mesh: Mesh, scale: f32, widen: f32) -> Mesh {
    let at = |p: [f32; 3]| p.map(|v| v * scale);
    let card = |card: Card| Card {
        base: at(card.base),
        tip: at(card.tip),
        width: card.width * scale * widen,
        ..card
    };
    Mesh {
        positions: mesh.positions.into_iter().map(at).collect(),
        cards: mesh.cards.into_iter().map(card).collect(),
        ..mesh
    }
}

/// One tree's bytes (format in the module docs).
fn encode(species: u32, tree: &Grown) -> Vec<u8> {
    let (near, far) = (&tree.near, &tree.far);
    let sizes = [near, far].map(|wood| [wood.positions.len(), wood.triangle_count()]);
    let counts = sizes.concat().into_iter().chain([near.cards.len(), 0]);
    let wood: usize = sizes.iter().map(|[v, t]| 12 * v + 6 * t).sum();
    // One buffer of the right size: collecting it byte by byte took as long
    // as growing the tree.
    let mut out = Vec::with_capacity(44 + wood + 32 * near.cards.len());
    let mut put = |bytes: &[u8]| out.extend_from_slice(bytes);
    put(MAGIC);
    put(&VERSION.to_le_bytes());
    put(&species.to_le_bytes());
    put(&tree.bare.to_le_bytes());
    put(&(tree.trunk_tris as u32).to_le_bytes());
    counts.for_each(|n| put(&(n as u32).to_le_bytes()));
    [near, far].into_iter().for_each(|wood| {
        let index = |i: u32| u16::try_from(i).expect("`grown` refuses more vertices");
        let positions = wood.positions.iter().flatten();
        positions.for_each(|v| put(&v.to_le_bytes()));
        let indices = wood.indices.iter();
        indices.for_each(|&i| put(&index(i).to_le_bytes()));
    });
    near.cards.iter().for_each(|card| {
        let line = card.base.iter().chain(&card.tip).chain([&card.width]);
        line.for_each(|v| put(&v.to_le_bytes()));
        put(&[card.part as u8, card.year, card.shade, card.fading.into()]);
    });
    out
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
            let foot = &t.near.positions[..6];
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

    /// Every value a habit may take is one flora does: its ranges are per
    /// field, so both ends of each will do.
    #[test]
    fn the_habits_stay_within_floras_ranges() {
        species().for_each(|s| {
            KINDS[s as usize].habits.iter().for_each(|habit| {
                [0, 1].into_iter().for_each(|end| {
                    let r = formed(s, habit, 1, |span| span[end]);
                    let number = |path: &str| {
                        let (module, field) = path.split_once('.').unwrap();
                        match module {
                            "form" => r.form.number(field),
                            "world" => r.world.number(field),
                            _ => r.noise.number(field),
                        }
                    };
                    [Form::HARD_RANGES, World::HARD_RANGES, Noise::HARD_RANGES]
                        .into_iter()
                        .flatten()
                        .for_each(|(path, lo, hi)| {
                            let v = number(path).unwrap();
                            assert!((*lo..=*hi).contains(&v), "{path} = {v}");
                        });
                });
            });
        });
    }

    /// Two seeds in five or more look like a tree, in every habit.
    #[test]
    fn the_habits_grow_trees() {
        species().for_each(|s| {
            let kind = &KINDS[s as usize];
            kind.habits.iter().for_each(|habit| {
                let grows_it =
                    |&seed: &u32| std::ptr::eq(habit_of(kind, &mut Mulberry32::new(seed)), habit);
                let seeds: Vec<u32> = (1..=600).filter(grows_it).collect();
                let trees: Vec<Grown> = seeds.iter().filter_map(|&seed| grown(s, seed)).collect();
                assert!(trees.len() * 5 > seeds.len() * 2, "{s}: {}", trees.len());
                trees.iter().for_each(|t| {
                    let height = t.near.cards.iter().map(|c| c.tip[1]).fold(0.0, f32::max);
                    assert!(t.bare > 2.0 && t.bare < 0.7 * height, "{}", t.bare);
                    assert!(t.near.triangle_count() < 6000, "low-poly");
                    // The far wood has the same trunk.
                    assert_eq!(t.far.positions[..6], t.near.positions[..6]);
                });
                let wood = |of: fn(&Grown) -> &Mesh| -> usize {
                    trees.iter().map(|t| of(t).triangle_count()).sum()
                };
                let (near, far) = (wood(|t| &t.near), wood(|t| &t.far));
                assert!(far * 4 < near * 3, "{s}: {far} of {near} far tris");
            });
        });
    }

    #[test]
    fn branches_left_out_get_no_wood() {
        species().for_each(|s| {
            (1..=40).for_each(|seed| {
                let form = drawn(s, seed);
                let mut tree = grow(&form);
                let whole = of_tree(&tree, &form);
                let n_stubs = tree.nodes.iter().filter(|node| node.stub).count();
                let n_axes = tree.axes().count();
                leave_out(&mut tree, |node| node.stub);
                let wood = of_tree(&tree, &form);
                assert_eq!(tree.axes().count(), n_axes - n_stubs);
                assert_eq!(wood.triangle_count() < whole.triangle_count(), n_stubs > 0);
                // The trunk is as it was, but for a stub that carries it on.
                assert!(first_tube(&wood.indices) >= first_tube(&whole.indices));
                assert_eq!(wood.cards, whole.cards);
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
