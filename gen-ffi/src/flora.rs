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
//! | | `fork` is how high the trunk goes before anything grows from it |
//! | vertices | `n_vertices × 3 f32`, Y up, the trunk's foot at the origin |
//! | tris | `n_tris × {u16 a, u16 b, u16 c, u16 part}`, counter-clockwise from outside; the trunk's first, one tube from the ground through the forks to its tip; `part` is flora's `Part` (0 wood; 2 needle, 3 leaf, 4 bud: flat kites, to be drawn from both sides) |

use flora_core::growth::grow;
use flora_core::mesh::{Mesh, card::Card, tree::of_tree};
use flora_core::species::fields::{SparseForm, SparseLeaves, SparseNeedles};
use flora_core::species::{Foliage, Resolved, load};
use std::ops::RangeInclusive;
use std::sync::LazyLock;

const MAGIC: &[u8; 4] = b"FLTR";
const VERSION: u32 = 3;

/// A species the game grows.
struct Kind {
    /// flora's species JSON, without what each tree chooses for itself.
    form: &'static str,
    /// How many times wider than flora's its needles or leaves are.
    widen: f32,
}

/// The species, in the order of `core.TreeShape.Species`. Both are stout, as
/// trunks fill hexes 2–3 m wide, with few, big needles or leaves: at that
/// size flora's own density would be tens of thousands of tris.
const KINDS: [Kind; 2] = [
    // A pine with level branches: flora's own conifers droop far more
    // (gravity 0.9), and then few fit over uneven ground.
    Kind {
        form: r#"{"class":"conifer",
            "form":{"baseR":6,"minR":0.03},
            "world":{"gravity":0.2},
            "foliage":{"density":2.2,"years":1,"fascicle":2,"len":6.5,"spread":60,"buds":false}}"#,
        // Few needles stand in for thousands: flora's own width is a hair.
        widen: 7.0,
    },
    // A broadleaf with a rising crown.
    Kind {
        form: r#"{"class":"broadleaf",
            "form":{"baseR":5,"trunkLen":14,"minR":0.03,"angle":48},
            "world":{"gravity":0.3,"light":0.7},
            "foliage":{"perTip":7,"size":4.5}}"#,
        widen: 1.0,
    },
];
/// `KINDS`' forms as flora reads them.
static FORMS: LazyLock<Vec<Resolved>> = LazyLock::new(|| {
    let read = |kind: &Kind| load(kind.form).unwrap_or_else(|e| panic!("a game species: {e}"));
    KINDS.iter().map(read).collect()
});
/// How many generations a tree may have (`core.trees.Choice` repeats it):
/// past it a full one may outgrow our `u16` indices. The other choices have
/// flora's own hard ranges.
const GENERATIONS: RangeInclusive<u32> = 3..=8;
/// Fewest tris of a tree with a crown: some seeds lose their branches
/// early and leave a bare stump.
const MIN_TRIS: usize = 350;

/// What one tree is grown from.
#[derive(Clone, Copy, Debug)]
struct Choice {
    /// Its place in `KINDS`.
    species: u32,
    /// How many times it forks, trunk to twig (flora's `form.depth`).
    generations: u32,
    /// How many times thinner than the species' own its trunk is, at the
    /// same crown: so many times taller and wider in trunk radii.
    slenderness: f32,
    /// How many times the species' own needles or leaves it has.
    foliage: f32,
    seed: u32,
}

/// One grown tree, scaled to a trunk radius of 1.
struct Grown {
    mesh: Mesh,
    trunk_tris: usize,
    /// How high its trunk's first fork is.
    fork: f32,
}

impl Choice {
    /// The species as flora grows it. Panics on a choice no tree can have: the
    /// game's settings are wrong then, and no other seed would help.
    fn resolved(&self) -> Resolved {
        assert!(GENERATIONS.contains(&self.generations), "{self:?}");
        let base = FORMS[self.species as usize].clone();
        let refused = |errors: Vec<String>| -> ! { panic!("{self:?}: {}", errors.join(" ")) };
        let form = base
            .form
            .with(&SparseForm {
                depth: Some(self.generations.into()),
                base_r: Some(base.form.base_r / f64::from(self.slenderness)),
                ..Default::default()
            })
            .unwrap_or_else(|e| refused(e));
        let times = f64::from(self.foliage);
        let foliage = match base.foliage {
            Foliage::Needles(needles) => needles
                .with(&SparseNeedles {
                    density: Some(needles.density * times),
                    ..Default::default()
                })
                .map(Foliage::Needles),
            Foliage::Leaves(leaves) => leaves
                .with(&SparseLeaves {
                    per_tip: Some((f64::from(leaves.per_tip) * times).round()),
                    ..Default::default()
                })
                .map(Foliage::Leaves),
            other => Ok(other),
        }
        .unwrap_or_else(|e| refused(e));
        Resolved {
            seed: self.seed,
            form,
            foliage,
            ..base
        }
    }

    /// The tree, or `None` for a seed that leaves a bare stump or more
    /// vertices than an index holds.
    fn grow(&self) -> Option<Grown> {
        let species = self.resolved();
        let tree = grow(&species);
        let widen = KINDS[self.species as usize].widen;
        let mesh = wider(of_tree(&tree, &species), widen).with_flat_cards();
        let suits =
            mesh.triangle_count() >= MIN_TRIS && mesh.positions.len() <= usize::from(u16::MAX) + 1;
        let scale = 1.0 / species.form.base_r as f32;
        suits.then(|| Grown {
            trunk_tris: first_tube(&mesh.indices),
            fork: tree.nodes[0].end().position.y as f32 * scale,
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
/// @param generations {u32} — how many times it forks (`GENERATIONS`).
/// @param slenderness {f32} — how many times thinner its trunk is.
/// @param foliage {f32} — how many times the needles or leaves.
/// @param seed {u32} — which tree of these.
/// @param out_len {*mut usize} — receives the byte count, 0 with null.
/// @returns {*mut u8} the bytes, or null if this seed's tree is a bare stump
///   or too big: try another. A choice no tree can have stops the game.
///
/// # Safety
/// `out_len` must be valid for a write.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fl_tree(
    species: u32,
    generations: u32,
    slenderness: f32,
    foliage: f32,
    seed: u32,
    out_len: *mut usize,
) -> *mut u8 {
    let choice = Choice {
        species,
        generations,
        slenderness,
        foliage,
        seed,
    };
    let bytes = choice
        .grow()
        .map_or_else(Vec::new, |tree| encode(species, &tree));
    unsafe { crate::hand_over(bytes, out_len) }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Trees per species in the fixture.
    const PER_KIND: usize = 6;

    fn choice(species: u32, seed: u32) -> Choice {
        Choice {
            species,
            generations: 5,
            slenderness: 1.0,
            foliage: 1.0,
            seed,
        }
    }

    /// A species' first seeds that grow, as the game asks for them today.
    fn firsts(species: u32) -> impl Iterator<Item = Grown> {
        (1..)
            .filter_map(move |seed| choice(species, seed).grow())
            .take(PER_KIND)
    }

    fn species() -> std::ops::Range<u32> {
        0..KINDS.len() as u32
    }

    fn highest(tree: &Grown) -> f32 {
        tree.mesh.positions.iter().map(|p| p[1]).fold(0.0, f32::max)
    }

    #[test]
    fn every_species_stands_on_a_level_hexagon() {
        species().flat_map(firsts).for_each(|t| {
            // The trunk's foot is a hexagon of radius 1, level on the ground.
            let foot = &t.mesh.positions[..6];
            assert!(foot.iter().all(|p| p[1] == 0.0));
            assert!(foot.iter().all(|p| (p[0].hypot(p[2]) - 1.0).abs() < 1e-5));
            assert!((foot[0][2].abs()) < 1e-5, "a corner on +X, as the cells'");
            assert!(t.mesh.triangle_count() < 3000, "low-poly");
        });
    }

    #[test]
    fn the_same_choice_grows_the_same_bytes() {
        species().for_each(|s| {
            let bytes = || encode(s, &choice(s, 3).grow().unwrap());
            assert_eq!(bytes(), bytes());
        });
    }

    #[test]
    fn a_slender_tree_is_taller_and_a_fuller_one_has_more_cards() {
        species().for_each(|s| {
            let stout = choice(s, 3).grow().unwrap();
            let slender = Choice {
                slenderness: 2.0,
                ..choice(s, 3)
            };
            let ratio = highest(&slender.grow().unwrap()) / highest(&stout);
            assert!((1.8..2.2).contains(&ratio), "{ratio}");
            let full = Choice {
                foliage: 2.0,
                ..choice(s, 3)
            };
            let cards = |t: &Grown| t.mesh.parts.iter().filter(|&&p| p as u8 != 0).count();
            assert!(cards(&full.grow().unwrap()) > cards(&stout) * 3 / 2);
        });
    }

    #[test]
    fn the_biggest_trees_fit_their_indices() {
        species().for_each(|s| {
            let most = |seed| Choice {
                generations: *GENERATIONS.end(),
                slenderness: 4.0,
                foliage: 2.0,
                ..choice(s, seed)
            };
            assert!((1..=40).any(|seed| most(seed).grow().is_some()));
        });
    }

    #[test]
    fn a_choice_no_tree_can_have_panics() {
        let good = choice(1, 3);
        [
            Choice { species: 2, ..good },
            Choice {
                generations: 9,
                ..good
            },
            Choice {
                slenderness: f32::NAN,
                ..good
            },
            // 21 leaves a tip; flora allows 16.
            Choice {
                foliage: 3.0,
                ..good
            },
        ]
        .into_iter()
        .for_each(|c| assert!(std::panic::catch_unwind(|| c.resolved()).is_err(), "{c:?}"));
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
