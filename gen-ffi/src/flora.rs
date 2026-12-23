//! The game's trees, grown by flora-core: a small library made once at
//! startup, which `src/core/TreeLibrary.zig` reads in place. flora does the
//! growing; this file only holds the species the game chose, picks the seeds
//! that suit it, and encodes them. The same seeds give the same trees on
//! every platform (flora has its own maths), so the game's tests read a copy
//! (`src/core/testdata/trees.bin`).
//!
//! Lengths are in trunk radii: a tree is scaled to the cell it stands in.
//!
//! | part | layout (little-endian) |
//! |---|---|
//! | header (12 B) | `"FLTR"`, `u32 2`, `u32 n_trees` |
//! | per tree | `u32 species`, `u32 n_vertices`, `u32 n_tris`, `u32 n_trunk_tris`, `f32 fork` |
//! | | `fork` is how high the trunk goes before anything grows from it |
//! | vertices | `n_vertices × 3 f32`, Y up, the trunk's foot at the origin |
//! | tris | `n_tris × {u16 a, u16 b, u16 c, u16 part}`, counter-clockwise from outside; the trunk's first, one tube from the ground through the forks to its tip; `part` is flora's `Part` (0 wood; 2 needle, 3 leaf, 4 bud: flat kites, to be drawn from both sides) |

use flora_core::growth::grow;
use flora_core::mesh::{Mesh, card::Card, tree::of_tree};
use flora_core::species::{Resolved, load};

const MAGIC: &[u8; 4] = b"FLTR";
const VERSION: u32 = 2;

/// A species the game grows, and which of its seeds make the library.
struct Kind {
    /// flora's species JSON, without a seed.
    form: &'static str,
    /// How many times wider than flora's its needles or leaves are.
    widen: f32,
    /// How tall a tree may be, in trunk radii.
    height: [f32; 2],
}

/// The library's species, in the order of `core.TreeLibrary.Species`. Both
/// are stout, as trunks fill hexes 2–3 m wide, with few, big needles or
/// leaves: at that size flora's own density would be tens of thousands of tris.
const KINDS: [Kind; 2] = [
    // A pine with level, drooping branches.
    Kind {
        form: r#"{"class":"conifer",
            "form":{"depth":5,"baseR":6,"minR":0.03},
            "foliage":{"density":2.2,"years":1,"fascicle":2,"len":6.5,"spread":60,"buds":false}}"#,
        // Few needles stand in for thousands: flora's own width is a hair.
        widen: 7.0,
        height: [6.0, 10.0],
    },
    // A broadleaf with a rising crown.
    Kind {
        form: r#"{"class":"broadleaf",
            "form":{"depth":5,"baseR":5,"trunkLen":14,"minR":0.03,"angle":48},
            "world":{"gravity":0.3,"light":0.7},
            "foliage":{"perTip":7,"size":4.5}}"#,
        widen: 1.0,
        height: [6.0, 11.0],
    },
];
/// Trees per species.
const PER_KIND: usize = 6;
/// Seeds tried per species before giving up.
const SEEDS: u32 = 500;
/// A crown's farthest reach from the trunk's axis, in trunk radii.
/// `core.TreeLibrary` refuses a longer one: which cells a tree may stand over
/// is worked out from it.
const MAX_REACH: f32 = 6.5;
/// Fewest tris of a tree with a crown: some seeds lose their branches
/// early and leave a bare stump.
const MIN_TRIS: usize = 350;

/// One grown tree, scaled to a trunk radius of 1.
struct Grown {
    mesh: Mesh,
    trunk_tris: usize,
    /// How high its trunk's first fork is.
    fork: f32,
}

impl Kind {
    /// The tree of `species`, this kind's with one seed, or `None` if it
    /// doesn't suit the game.
    fn tree(&self, species: Resolved) -> Option<Grown> {
        let tree = grow(&species);
        let mesh = wider(of_tree(&tree, &species), self.widen).with_flat_cards();
        let scale = 1.0 / species.form.base_r as f32;
        let positions: Vec<[f32; 3]> = mesh
            .positions
            .iter()
            .map(|p| p.map(|v| v * scale))
            .collect();
        let most = |of: fn(&[f32; 3]) -> f32| positions.iter().map(of).fold(0.0, f32::max);
        let height = most(|p| p[1]);
        let reach = most(|p| p[0].hypot(p[2]));
        let suits = (self.height[0]..=self.height[1]).contains(&height)
            && reach <= MAX_REACH
            && mesh.triangle_count() >= MIN_TRIS;
        suits.then(|| Grown {
            trunk_tris: first_tube(&mesh.indices),
            fork: tree.nodes[0].end().position.y as f32 * scale,
            mesh: Mesh { positions, ..mesh },
        })
    }

    /// Its first `PER_KIND` seeds' trees that suit the game.
    fn trees(&self) -> impl Iterator<Item = Grown> + '_ {
        let form = load(self.form).unwrap_or_else(|e| panic!("the game's own species: {e}"));
        (1..=SEEDS)
            .filter_map(move |seed| {
                self.tree(Resolved {
                    seed,
                    ..form.clone()
                })
            })
            .take(PER_KIND)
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
fn encode(species: usize, tree: &Grown) -> Vec<u8> {
    let mesh = &tree.mesh;
    let index = |i: u32| u16::try_from(i).expect("a game tree has fewer than 65536 vertices");
    let counts = [
        species,
        mesh.positions.len(),
        mesh.triangle_count(),
        tree.trunk_tris,
    ];
    let head = counts.into_iter().flat_map(|n| (n as u32).to_le_bytes());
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
    head.chain(tree.fork.to_le_bytes())
        .chain(vertices)
        .chain(tris)
        .collect()
}

/// The whole library (format in the module docs).
pub fn library_bytes() -> Vec<u8> {
    let trees: Vec<Vec<u8>> = KINDS
        .iter()
        .enumerate()
        .flat_map(|(i, kind)| kind.trees().map(move |tree| encode(i, &tree)))
        .collect();
    [
        MAGIC.to_vec(),
        VERSION.to_le_bytes().to_vec(),
        (trees.len() as u32).to_le_bytes().to_vec(),
        trees.concat(),
    ]
    .concat()
}

/// `library_bytes` for the game; free them with `gen_free`.
///
/// @param out_len {*mut usize} — receives the byte count.
/// @returns {*mut u8} the bytes, never null.
///
/// # Safety
/// `out_len` must be valid for a write.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fl_trees(out_len: *mut usize) -> *mut u8 {
    unsafe { crate::hand_over(library_bytes(), out_len) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_kind_fills_its_place_in_the_library() {
        KINDS.iter().for_each(|kind| {
            let trees: Vec<Grown> = kind.trees().collect();
            assert_eq!(trees.len(), PER_KIND);
            trees.iter().for_each(|t| {
                // The trunk's foot is a hexagon of radius 1, level on the ground.
                let foot = &t.mesh.positions[..6];
                assert!(foot.iter().all(|p| p[1] == 0.0));
                assert!(foot.iter().all(|p| (p[0].hypot(p[2]) - 1.0).abs() < 1e-5));
                assert!((foot[0][2].abs()) < 1e-5, "a corner on +X, as the cells'");
                assert!(t.mesh.triangle_count() < 2000, "low-poly");
            });
        });
    }

    #[test]
    fn library_fixture_is_current() {
        crate::tests::fixture_holds("trees.bin", &library_bytes());
    }
}
