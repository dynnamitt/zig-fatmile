//! The game's trees and its undergrowth, young plants of ten more species,
//! grown by flora-core one at a time as the player walks: `src/core/trees.zig`
//! and `src/core/undergrowth.zig` pick what each is grown from, and
//! `src/core/TreeShape.zig` reads it in place. flora does the growing; this
//! file only holds the species the game chose and encodes the result. The
//! same choices give the same tree on every platform (flora has its own
//! maths), so the game's tests read copies (`src/core/testdata/trees.bin`,
//! `undergrowth.bin`).
//!
//! Lengths are in trunk radii: a tree is scaled to the cell it stands in, a
//! young plant to the height it drew.
//!
//! | part | layout (little-endian) |
//! |---|---|
//! | header (44 B) | `"FLTR"`, `u32 4`, `u32 species`, `f32 bare`, `u32 n_trunk_tris`, then `u32 n_vertices`, `u32 n_tris` of the near wood and of the far, `u32 n_cards`, `u32 0` |
//! | | `bare` is how high the bare trunk goes up over its foot |
//! | near wood | `n_vertices × 3 f32`, Y up, the trunk's foot at the origin; `n_tris × 3 u16`, counter-clockwise from outside; the trunk's first, one tube from the ground through the forks to its tip |
//! | far wood | likewise, without the thin branches that foliage hides from afar (`Kind::far_twig`) |
//! | cards | `n_cards` needles, leaves or buds, 32 B each as flora's `Card` lays them out: `3 f32 base`, `3 f32 tip`, `f32 width`, `u8 part` (2 needle, 3 leaf, 4 bud), `u8 year`, `u8 shade`, `u8 fading`. The game's shader widens a leaf so it faces the camera; a needle is drawn as a tuft (`core.TreeShape.Card.tuft`) |

use flora_core::foliage::cards_of;
use flora_core::growth::{Node, Tree, trunk::shaped};
use flora_core::maths::{random::Mulberry32, vector::Vec3};
use flora_core::mesh::{Mesh, card::Card, tree::of_tree};
use flora_core::species::fields::{Form, Noise, World};
use flora_core::species::{Foliage, Resolved, hard_range, load};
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
    /// How far the trunk leans, and how far it bends one way, then the other,
    /// in degrees.
    lean: Span,
    bend: Span,
}

/// The lean and bend of a trunk that stands straight.
const STRAIGHT: Span = [0.0, 0.0];

/// A species the game grows.
struct Kind {
    /// Its name in `core.TreeShape.Species`.
    #[cfg_attr(not(test), expect(dead_code, reason = "for the tests and fixtures"))]
    name: &'static str,
    /// flora's species JSON: what all its trees share.
    form: &'static str,
    /// Each as likely as the next.
    habits: &'static [Habit],
    /// How many times wider than flora's its needles or leaves are: few
    /// stand in for thousands. A needle's is how wide the tuft gets that the
    /// game draws for it (`core.TreeShape.Card.tuft`).
    widen: f32,
    /// Farthest a crown may reach, over the tree's height; the game spaces
    /// the young plants by it (`core.undergrowth.Kind.reach`).
    max_reach: f32,
    /// The thinnest branch of the far wood, over the trunk's radius. Picked
    /// with flora's client: from here up, at least 98% of a tree's outline is
    /// the same without the rest.
    far_twig: f64,
    looks: Looks,
}

/// What a plant must be to look like its kind (`looks_natural`); a seed that
/// grows anything else gives none.
struct Looks {
    /// Its height, in trunk radii.
    height: RangeInclusive<f64>,
    /// Its fewest needles or leaves.
    min_cards: usize,
    /// How far up its lowest foliage hangs, over its height.
    bare: RangeInclusive<f64>,
    /// How far beside its foot its foliage may balance, over its height.
    max_offset: f64,
    /// How much wider than its `Kind::max_reach` its crown may be.
    wider: f64,
}

impl Looks {
    /// What it must be once the game posed it (`Pose`): strange. It may hang
    /// further off its foot and lower, reach wider, and be shorter and thinner.
    fn strange(&self) -> Looks {
        Looks {
            height: self.height.start() - 10.0..=*self.height.end(),
            min_cards: self.min_cards * 3 / 5,
            bare: self.bare.start() - 0.15..=*self.bare.end(),
            max_offset: self.max_offset + 0.25,
            wider: self.wider + 0.35,
        }
    }
}

/// A tree's: a natural height, and a full crown clear of the ground.
const TREE: Looks = Looks {
    height: 22.0..=48.0,
    min_cards: 200,
    bare: 0.12..=0.58,
    max_offset: 0.1,
    wider: 0.0,
};
/// A young plant's: it may lean, and its foliage may start at the ground.
const YOUNG: Looks = Looks {
    height: 14.0..=90.0,
    min_cards: 12,
    bare: -0.1..=0.75,
    max_offset: 0.35,
    wider: 0.0,
};

/// How far a branch strays, in degrees, and how much its length does.
const JITTER: Span = [6.0, 11.0];
const LEN_NOISE: Span = [0.12, 0.2];

/// The species, in the order of `core.TreeShape.Species`: the two trees, then
/// the young plants of the undergrowth. Their proportions were picked from
/// sheets of random plants shot by flora's client (`species_sheet`).
const KINDS: [Kind; 12] = [
    Kind {
        name: "pine",
        form: r#"{"class":"conifer",
            "form":{"trunkLen":10},
            "noise":{"death":0.08,"wobble":0.05},
            "foliage":{"density":1,"years":3,"fascicle":1,"len":7,"spread":55,"buds":false}}"#,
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
                lean: STRAIGHT,
                bend: STRAIGHT,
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
                lean: STRAIGHT,
                bend: STRAIGHT,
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
                lean: STRAIGHT,
                bend: STRAIGHT,
            },
        ],
        widen: 45.0,
        max_reach: 0.5,
        far_twig: 0.3,
        looks: TREE,
    },
    Kind {
        name: "broadleaf",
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
                lean: STRAIGHT,
                bend: STRAIGHT,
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
                lean: STRAIGHT,
                bend: STRAIGHT,
            },
        ],
        widen: 1.5,
        max_reach: 0.7,
        far_twig: 0.25,
        looks: TREE,
    },
    // A young pine: short whorls round a straight stem.
    Kind {
        name: "young_pine",
        form: r#"{"class":"conifer",
            "form":{"trunkLen":9},
            "noise":{"death":0.05,"wobble":0.06},
            "foliage":{"density":1,"years":2,"fascicle":1,"len":6,"spread":50,"buds":false}}"#,
        habits: &[Habit {
            depth: 5,
            kids: 4,
            min_r: 0.17,
            rad_side: 0.36,
            deflect: 0.0,
            base_r: [0.7, 1.0],
            angle: [62.0, 80.0],
            len_side: [0.5, 0.62],
            len_lead: [0.84, 0.92],
            gravity: [-0.1, 0.15],
            light: [0.5, 0.9],
            prune: [0.0, 0.08],
            lean: [0.0, 6.0],
            bend: [-12.0, 12.0],
        }],
        widen: 40.0,
        max_reach: 0.7,
        far_twig: 0.45,
        looks: YOUNG,
    },
    // A crooked pine, bent by wind and snow.
    Kind {
        name: "crooked_pine",
        form: r#"{"class":"conifer",
            "form":{"trunkLen":14},
            "noise":{"death":0.05,"wobble":0.06},
            "foliage":{"density":1,"years":2,"fascicle":1,"len":6,"spread":50,"buds":false}}"#,
        habits: &[Habit {
            depth: 4,
            kids: 4,
            min_r: 0.17,
            rad_side: 0.4,
            deflect: 0.0,
            base_r: [0.6, 0.9],
            angle: [45.0, 70.0],
            len_side: [0.4, 0.55],
            len_lead: [0.72, 0.85],
            gravity: [0.0, 0.3],
            light: [0.4, 0.9],
            prune: [0.0, 0.25],
            lean: [4.0, 20.0],
            bend: [-40.0, 40.0],
        }],
        widen: 40.0,
        max_reach: 0.8,
        far_twig: 0.45,
        looks: YOUNG,
    },
    // A juniper: a narrow bunch of upright branches.
    Kind {
        name: "juniper",
        form: r#"{"class":"conifer",
            "form":{"trunkLen":9},
            "noise":{"death":0.05,"wobble":0.06},
            "foliage":{"density":1,"years":2,"fascicle":1,"len":4,"spread":40,"buds":false}}"#,
        habits: &[Habit {
            depth: 4,
            kids: 4,
            min_r: 0.17,
            rad_side: 0.5,
            deflect: 0.2,
            base_r: [0.7, 0.9],
            angle: [14.0, 26.0],
            len_side: [0.7, 0.95],
            len_lead: [0.8, 0.95],
            gravity: [-0.2, 0.0],
            light: [0.6, 1.1],
            prune: [0.0, 0.0],
            lean: [0.0, 8.0],
            bend: STRAIGHT,
        }],
        widen: 28.0,
        max_reach: 0.8,
        far_twig: 0.4,
        looks: YOUNG,
    },
    // A creeping juniper: long arms low over the ground.
    Kind {
        name: "creeper",
        form: r#"{"class":"conifer",
            "form":{"trunkLen":9},
            "noise":{"death":0.05,"wobble":0.06},
            "foliage":{"density":1,"years":2,"fascicle":1,"len":4,"spread":40,"buds":false}}"#,
        habits: &[Habit {
            depth: 4,
            kids: 4,
            min_r: 0.17,
            rad_side: 0.5,
            deflect: 0.6,
            base_r: [0.7, 0.9],
            angle: [58.0, 76.0],
            len_side: [0.75, 1.0],
            len_lead: [0.7, 0.9],
            gravity: [0.0, 0.2],
            light: [0.3, 0.6],
            prune: [0.0, 0.0],
            lean: [0.0, 12.0],
            bend: STRAIGHT,
        }],
        widen: 28.0,
        max_reach: 2.5,
        far_twig: 0.4,
        looks: YOUNG,
    },
    // A broadleaf sapling: a crooked stem under a small forked crown.
    Kind {
        name: "sapling",
        form: r#"{"class":"broadleaf",
            "form":{"trunkLen":16},
            "noise":{"death":0.05,"wobble":0.08},
            "foliage":{"perTip":5,"size":4}}"#,
        habits: &[Habit {
            depth: 4,
            kids: 2,
            min_r: 0.16,
            rad_side: 0.5,
            deflect: 0.15,
            base_r: [0.6, 0.9],
            angle: [30.0, 48.0],
            len_side: [0.45, 0.65],
            len_lead: [0.68, 0.82],
            gravity: [0.0, 0.2],
            light: [0.5, 0.9],
            prune: [0.0, 0.2],
            lean: [2.0, 14.0],
            bend: [-35.0, 35.0],
        }],
        widen: 1.6,
        max_reach: 0.8,
        far_twig: 0.35,
        looks: YOUNG,
    },
    // A whip: one long shoot, leaves all the way up.
    Kind {
        name: "whip",
        form: r#"{"class":"broadleaf",
            "form":{"trunkLen":11},
            "noise":{"death":0.05,"wobble":0.08},
            "foliage":{"perTip":4,"size":4.5}}"#,
        habits: &[Habit {
            depth: 6,
            kids: 2,
            min_r: 0.26,
            rad_side: 0.4,
            deflect: 0.0,
            base_r: [0.6, 0.8],
            angle: [45.0, 65.0],
            len_side: [0.35, 0.5],
            len_lead: [0.86, 0.95],
            gravity: [0.0, 0.2],
            light: [0.5, 0.9],
            prune: [0.1, 0.3],
            lean: [2.0, 14.0],
            bend: [-30.0, 30.0],
        }],
        widen: 1.8,
        max_reach: 0.6,
        far_twig: 0.45,
        looks: YOUNG,
    },
    // A round bush, forking from the ground up.
    Kind {
        name: "bush",
        form: r#"{"class":"shrub",
            "form":{"trunkLen":9},
            "noise":{"death":0.05,"wobble":0.08},
            "foliage":{"perTip":4,"size":3.6}}"#,
        habits: &[Habit {
            depth: 4,
            kids: 3,
            min_r: 0.16,
            rad_side: 0.6,
            deflect: 0.6,
            base_r: [0.6, 0.9],
            angle: [30.0, 46.0],
            len_side: [0.8, 1.0],
            len_lead: [0.75, 0.95],
            gravity: [0.0, 0.25],
            light: [0.3, 0.7],
            prune: [0.0, 0.0],
            lean: [0.0, 12.0],
            bend: STRAIGHT,
        }],
        widen: 1.6,
        max_reach: 1.3,
        far_twig: 0.45,
        looks: YOUNG,
    },
    // A willow bush: thin rods with a cloud of leaves at their tips.
    Kind {
        name: "willow",
        form: r#"{"class":"shrub",
            "form":{"trunkLen":10},
            "noise":{"death":0.05,"wobble":0.08},
            "foliage":{"perTip":5,"size":4.5}}"#,
        habits: &[Habit {
            depth: 3,
            kids: 3,
            min_r: 0.13,
            rad_side: 0.5,
            deflect: 0.4,
            base_r: [0.6, 0.8],
            angle: [16.0, 34.0],
            len_side: [0.8, 1.0],
            len_lead: [0.85, 1.0],
            gravity: [0.5, 1.0],
            light: [0.2, 0.6],
            prune: [0.0, 0.0],
            lean: [0.0, 12.0],
            bend: STRAIGHT,
        }],
        widen: 1.1,
        max_reach: 1.2,
        far_twig: 0.35,
        looks: YOUNG,
    },
    // A tall herb: one green stalk in leaf.
    Kind {
        name: "herb",
        form: r#"{"class":"herb",
            "form":{"trunkLen":6},
            "noise":{"death":0.05,"wobble":0.08},
            "wood":{"domes":false},
            "foliage":{"perTip":3,"size":3}}"#,
        habits: &[Habit {
            depth: 7,
            kids: 3,
            min_r: 0.25,
            rad_side: 0.36,
            deflect: 0.0,
            base_r: [0.45, 0.6],
            angle: [40.0, 65.0],
            len_side: [0.35, 0.5],
            len_lead: [0.84, 0.93],
            gravity: [0.0, 0.3],
            light: [0.6, 1.1],
            prune: [0.0, 0.1],
            lean: [2.0, 18.0],
            bend: [-35.0, 35.0],
        }],
        widen: 1.3,
        max_reach: 0.8,
        far_twig: 0.45,
        looks: YOUNG,
    },
    // A tuft: a handful of stalks from one root, big leaves.
    Kind {
        name: "tuft",
        form: r#"{"class":"herb",
            "form":{"trunkLen":8},
            "noise":{"death":0.05,"wobble":0.08},
            "wood":{"domes":false},
            "foliage":{"perTip":3,"size":4.5}}"#,
        habits: &[Habit {
            depth: 2,
            kids: 6,
            min_r: 0.1,
            rad_side: 0.55,
            deflect: 0.3,
            base_r: [0.4, 0.5],
            angle: [20.0, 50.0],
            len_side: [0.8, 1.0],
            len_lead: [0.8, 1.0],
            gravity: [0.5, 1.0],
            light: [0.0, 0.4],
            prune: [0.0, 0.0],
            lean: [0.0, 8.0],
            bend: STRAIGHT,
        }],
        widen: 1.0,
        max_reach: 2.0,
        far_twig: 0.3,
        looks: YOUNG,
    },
];
/// `KINDS`' forms as flora reads them.
static FORMS: LazyLock<Vec<Resolved>> = LazyLock::new(|| {
    let read = |kind: &Kind| load(kind.form).unwrap_or_else(|e| panic!("a game species: {e}"));
    KINDS.iter().map(read).collect()
});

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
    let form = Form {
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
    };
    let world = World {
        gravity: within(habit.gravity),
        light: within(habit.light),
        prune: within(habit.prune),
    };
    let noise = Noise {
        jitter: within(JITTER),
        len_noise: within(LEN_NOISE),
        ..base.noise
    };
    // Last: moving a draw changes every tree of every world.
    let form = Form {
        trunk_lean: within(habit.lean),
        trunk_bend: within(habit.bend),
        ..form
    };
    Resolved {
        seed,
        form,
        world,
        noise,
        ..base.clone()
    }
}

/// What the game changes about one plant, on top of what its seed draws
/// (`core.TreeShape.Pose`, kept the same by `pose.tsv`).
#[repr(C)]
#[derive(Clone, Copy)]
pub struct Pose {
    /// Times its gravity: above 1 its branches hang, and reach for the light
    /// that much less; below 0 they rise.
    droop: f32,
    /// How far its trunk leans, and how far it bends one way, then the other,
    /// in degrees, on top of its habit's.
    lean: f32,
    bend: f32,
    /// How many times it bends.
    bends: f32,
}

impl Pose {
    /// `plant` in this pose, within what flora takes.
    fn applied(self, plant: Resolved) -> Resolved {
        let within = |path: &str, value: f64| {
            let range = hard_range(path).expect("flora has it");
            value.clamp(*range.start(), *range.end())
        };
        Resolved {
            form: Form {
                trunk_lean: within(
                    "form.trunkLean",
                    plant.form.trunk_lean + f64::from(self.lean),
                ),
                trunk_bend: within(
                    "form.trunkBend",
                    plant.form.trunk_bend + f64::from(self.bend),
                ),
                trunk_bends: within("form.trunkBends", f64::from(self.bends)),
                ..plant.form
            },
            world: World {
                gravity: within("world.gravity", plant.world.gravity * f64::from(self.droop)),
                light: plant.world.light / f64::from(self.droop.max(1.0)),
                ..plant.world
            },
            ..plant
        }
    }
}

/// One of a species' habits (`Habit`) for the game to show, which can't change it
/// (`core.Habit`, kept the same by `habit.tsv`).
#[repr(C)]
#[derive(Clone, Copy)]
pub struct ShownHabit {
    depth: u32,
    kids: u32,
    min_r: f32,
    rad_side: f32,
    deflect: f32,
    base_r: [f32; 2],
    angle: [f32; 2],
    len_side: [f32; 2],
    len_lead: [f32; 2],
    gravity: [f32; 2],
    light: [f32; 2],
    prune: [f32; 2],
    lean: [f32; 2],
    bend: [f32; 2],
}

impl From<&Habit> for ShownHabit {
    fn from(habit: &Habit) -> ShownHabit {
        let span = |span: Span| span.map(|v| v as f32);
        ShownHabit {
            depth: habit.depth,
            kids: habit.kids,
            min_r: habit.min_r as f32,
            rad_side: habit.rad_side as f32,
            deflect: habit.deflect as f32,
            base_r: span(habit.base_r),
            angle: span(habit.angle),
            len_side: span(habit.len_side),
            len_lead: span(habit.len_lead),
            gravity: span(habit.gravity),
            light: span(habit.light),
            prune: span(habit.prune),
            lean: span(habit.lean),
            bend: span(habit.bend),
        }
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
///
/// - `pose`: `None` as the seed has it.
fn grown(species: u32, seed: u32, pose: Option<&Pose>) -> Option<Grown> {
    let kind = &KINDS[species as usize];
    let plain = drawn(species, seed);
    let (form, looks) = match pose {
        None => (plain, &kind.looks),
        Some(pose) => (pose.applied(plain), &kind.looks.strange()),
    };
    let mut tree = shaped(&form);
    let cards = cards_of(&tree, &form);
    if !looks_natural(&tree, &cards, looks, kind.max_reach) {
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

/// How high the trunk goes over its foot before a living branch leaves it: what
/// stops a walker.
fn bare_trunk(tree: &Tree) -> f64 {
    let trunk = tree.axes().next().expect("a tree has a trunk");
    let branches = |node: &Node| tree.kids(node).iter().any(|kid| !kid.leads && !kid.stub);
    let forks = trunk.iter().position(|n| branches(n)).unwrap_or(0);
    trunk[forks].end().position.y
}

/// Whether a plant has the `looks` it must: a natural height for its trunk, and a
/// full crown that starts as high as it should, balances over its foot and
/// isn't too wide.
///
/// - `max_reach`: its `Kind`'s.
///
/// Asked before any of it is meshed: nearly half the seeds end here.
fn looks_natural(tree: &Tree, cards: &[Card], looks: &Looks, max_reach: f32) -> bool {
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
    cards.len() >= looks.min_cards
        && looks
            .height
            .contains(&(height / tree.nodes[0].start_radius))
        && reach <= (f64::from(max_reach) + looks.wider) * height
        && looks.bare.contains(&(f64::from(lowest) / height))
        && middle(0).hypot(middle(2)) <= looks.max_offset * height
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
/// @param pose {*const Pose} — what the game changes about it; null for nothing.
/// @param out_len {*mut usize} — receives the byte count, 0 with null.
/// @returns {*mut u8} the bytes, or null if this seed's tree doesn't look
///   like one: try another. A species there isn't stops the game.
///
/// # Safety
/// `pose` must be null or valid for a read, `out_len` valid for a write.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fl_tree(
    species: u32,
    seed: u32,
    pose: Option<&Pose>,
    out_len: *mut usize,
) -> *mut u8 {
    let bytes = grown(species, seed, pose).map_or_else(Vec::new, |tree| encode(species, &tree));
    unsafe { crate::hand_over(bytes, out_len) }
}

/// Writes one of a species' habits to `out`.
///
/// @param species {u32} — its place in `KINDS`.
/// @param index {u32} — which habit, from 0 on.
/// @returns {bool} false, with `out` as it was, if there is no such habit.
///
/// # Safety
/// `out` must be valid for a write.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fl_habit(species: u32, index: u32, out: *mut ShownHabit) -> bool {
    let kind = KINDS.get(species as usize);
    let habit = kind.and_then(|kind| kind.habits.get(index as usize));
    habit
        .map(|habit| unsafe { out.write(habit.into()) })
        .is_some()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Trees per species in the fixture.
    const PER_KIND: usize = 6;

    /// A species' seeds that grow, and what they grow.
    fn seeded(species: u32) -> impl Iterator<Item = (u32, Grown)> {
        (1..).filter_map(move |seed| Some((seed, grown(species, seed, None)?)))
    }

    /// What a species' first seeds grow.
    fn firsts(species: u32) -> impl Iterator<Item = Grown> {
        seeded(species).map(|(_, plant)| plant).take(PER_KIND)
    }

    fn species() -> std::ops::Range<u32> {
        0..KINDS.len() as u32
    }

    /// The mean of `of` over `plants`.
    fn mean(plants: &[Grown], of: impl Fn(&Grown) -> f32) -> f32 {
        plants.iter().map(of).sum::<f32>() / plants.len() as f32
    }

    /// How many species are trees; the young ones come after.
    const N_TREES: u32 = 2;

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
                let trees: Vec<Grown> = seeds
                    .iter()
                    .filter_map(|&seed| grown(s, seed, None))
                    .collect();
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
                // A young plant may be too small to have thin branches.
                let saves = if s < N_TREES { 3 } else { 4 };
                assert!(far * 4 <= near * saves, "{s}: {far} of {near} far tris");
            });
        });
    }

    #[test]
    fn branches_left_out_get_no_wood() {
        species().for_each(|s| {
            (1..=40).for_each(|seed| {
                let form = drawn(s, seed);
                let mut tree = shaped(&form);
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

    /// Species files for flora's client, to look at: `SHEET=<folder> cargo test
    /// species_sheet -- --ignored`, then `flora-client --snapshots`. Prints
    /// what each species costs, over its first plants.
    #[test]
    #[ignore = "writes files"]
    fn species_sheet() {
        let folder = std::env::var("SHEET").expect("SHEET names the folder to write to");
        species().for_each(|s| {
            let name = KINDS[s as usize].name;
            let (seeds, plants): (Vec<u32>, Vec<Grown>) = seeded(s).take(10).unzip();
            println!(
                "{name}: widen {}, near {:.0} tris, far {:.0}, {:.0} cards, bare {:.1}, height {:.1}, seeds {seeds:?}",
                KINDS[s as usize].widen,
                mean(&plants, |p| p.near.triangle_count() as f32),
                mean(&plants, |p| p.far.triangle_count() as f32),
                mean(&plants, |p| p.near.cards.len() as f32),
                mean(&plants, |p| p.bare),
                mean(&plants, |p| p.near.cards.iter().map(|c| c.tip[1]).fold(0.0, f32::max)),
            );
            seeds.iter().for_each(|&seed| {
                let json = serde_json::to_string_pretty(&drawn(s, seed)).unwrap();
                std::fs::write(format!("{folder}/{s:02}-{name}-{seed:03}.json"), json).unwrap();
            });
        });
    }

    /// A pose that changes nothing.
    const PLAIN: Pose = Pose {
        droop: 1.0,
        lean: 0.0,
        bend: 0.0,
        bends: 2.0,
    };

    #[test]
    fn a_plain_pose_changes_nothing() {
        species().for_each(|s| {
            let (posed, plain) = (PLAIN.applied(drawn(s, 3)), drawn(s, 3));
            assert_eq!((posed.form, posed.world), (plain.form, plain.world));
        });
    }

    #[test]
    fn a_pose_stays_within_floras_ranges() {
        let wild = |much: f32| Pose {
            droop: much,
            lean: much,
            bend: much,
            bends: much,
        };
        // Not the young ones, some of whose own gravity lifts.
        (0..N_TREES).for_each(|s| {
            [
                (1000.0, (1.5, 60.0, 110.0, 6.0)),
                (-1000.0, (-0.5, 0.0, -110.0, 1.0)),
            ]
            .into_iter()
            .for_each(|(much, ends)| {
                let Resolved { form, world, .. } = wild(much).applied(drawn(s, 3));
                let bends = (form.trunk_lean, form.trunk_bend, form.trunk_bends);
                assert_eq!((world.gravity, bends.0, bends.1, bends.2), ends);
            });
        });
    }

    #[test]
    fn pose_table_is_current() {
        // Zig checks its own `Pose` against this one.
        let table = [
            ("droop", std::mem::offset_of!(Pose, droop)),
            ("lean", std::mem::offset_of!(Pose, lean)),
            ("bend", std::mem::offset_of!(Pose, bend)),
            ("bends", std::mem::offset_of!(Pose, bends)),
        ]
        .map(|(name, at)| format!("{name}\t{at}\n"))
        .concat();
        crate::tests::fixture_holds("pose.tsv", table.as_bytes());
    }

    #[test]
    fn habit_table_is_current() {
        // Zig checks its own `Habit` against this one.
        let table = [
            ("depth", std::mem::offset_of!(ShownHabit, depth)),
            ("kids", std::mem::offset_of!(ShownHabit, kids)),
            ("min_r", std::mem::offset_of!(ShownHabit, min_r)),
            ("rad_side", std::mem::offset_of!(ShownHabit, rad_side)),
            ("deflect", std::mem::offset_of!(ShownHabit, deflect)),
            ("base_r", std::mem::offset_of!(ShownHabit, base_r)),
            ("angle", std::mem::offset_of!(ShownHabit, angle)),
            ("len_side", std::mem::offset_of!(ShownHabit, len_side)),
            ("len_lead", std::mem::offset_of!(ShownHabit, len_lead)),
            ("gravity", std::mem::offset_of!(ShownHabit, gravity)),
            ("light", std::mem::offset_of!(ShownHabit, light)),
            ("prune", std::mem::offset_of!(ShownHabit, prune)),
            ("lean", std::mem::offset_of!(ShownHabit, lean)),
            ("bend", std::mem::offset_of!(ShownHabit, bend)),
        ]
        .map(|(name, at)| format!("{name}\t{at}\n"))
        .concat();
        crate::tests::fixture_holds("habit.tsv", table.as_bytes());
    }

    #[test]
    fn every_habit_is_handed_over_and_no_more() {
        let habits = |s: u32| {
            (0..).map_while(move |i| {
                let mut out = std::mem::MaybeUninit::<ShownHabit>::uninit();
                unsafe { fl_habit(s, i, out.as_mut_ptr()).then(|| out.assume_init()) }
            })
        };
        species().for_each(|s| {
            let own = KINDS[s as usize].habits;
            assert_eq!(habits(s).count(), own.len());
            habits(s).zip(own).for_each(|(shown, habit)| {
                assert_eq!(
                    (shown.depth, shown.bend[1]),
                    (habit.depth, habit.bend[1] as f32)
                );
            });
        });
        assert_eq!(habits(KINDS.len() as u32).count(), 0);
    }

    #[test]
    fn posed_trees_hang_rise_and_bend() {
        // How low the foliage hangs, and how far the bare trunk strays.
        let of = |s: u32, pose: Option<Pose>| {
            let grown: Vec<Grown> = (1..40)
                .filter_map(|seed| grown(s, seed, pose.as_ref()))
                .collect();
            assert!(grown.len() >= 5, "species {s}: {} of 39 seeds", grown.len());
            let lowest = |g: &Grown| {
                g.near
                    .cards
                    .iter()
                    .map(|c| c.tip[1])
                    .fold(f32::MAX, f32::min)
            };
            let strays = |g: &Grown| {
                let foot = g.near.positions.iter().filter(|p| p[1] < g.bare);
                foot.map(|p| p[0].hypot(p[2])).fold(0.0, f32::max)
            };
            (mean(&grown, lowest), mean(&grown, strays))
        };
        let droop = |droop: f32| Some(Pose { droop, ..PLAIN });
        let bent = Some(Pose {
            bend: 80.0,
            bends: 3.0,
            ..PLAIN
        });
        (0..N_TREES).for_each(|s| {
            let (plain, straight) = of(s, None);
            assert!(of(s, droop(5.0)).0 < plain);
            // By more than a trunk's radius.
            assert!(of(s, bent).1 > straight + 1.0);
        });
        assert!(of(1, droop(-3.0)).0 > of(1, None).0);
    }

    /// The first `per_kind` plants of each of `kinds`, each plant's byte count
    /// (`u32`) before its bytes.
    fn fixture(kinds: std::ops::Range<u32>, per_kind: usize) -> Vec<u8> {
        kinds
            .flat_map(|s| firsts(s).take(per_kind).map(move |t| encode(s, &t)))
            .flat_map(|t| [&(t.len() as u32).to_le_bytes()[..], &t].concat())
            .collect()
    }

    #[test]
    fn species_table_is_current() {
        // Zig checks its own lists of the species against this one.
        let table: String = KINDS
            .iter()
            .map(|kind| format!("{}\t{}\n", kind.name, kind.max_reach))
            .collect();
        crate::tests::fixture_holds("species.tsv", table.as_bytes());
    }

    #[test]
    fn trees_fixture_is_current() {
        crate::tests::fixture_holds("trees.bin", &fixture(0..N_TREES, PER_KIND));
        let young = N_TREES..KINDS.len() as u32;
        crate::tests::fixture_holds("undergrowth.bin", &fixture(young, 2));
    }
}
