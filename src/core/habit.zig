//! One way flora grows a species, as gen-ffi hands it over (`fl_habit` in its
//! `flora.rs`, which holds the real ones: `KINDS`): the ranges each seed draws its
//! proportions from. Only to be shown: changing one changes no tree. gen-ffi keeps
//! the layout the same (`habit.tsv`).
pub const Habit = extern struct {
    /// How many times it forks, trunk to twig, and into how many.
    depth: u32,
    kids: u32,
    /// The thinnest branch, and a side branch's radius over its parent's.
    min_r: f32,
    rad_side: f32,
    /// How far the leader leans back from its side branches.
    deflect: f32,
    /// The trunk's radius: thinner is taller, in trunk radii.
    base_r: [2]f32,
    /// How far side branches lean from their parent, in degrees.
    angle: [2]f32,
    /// A side branch's length, and the leader's next one, over their parent's.
    len_side: [2]f32,
    len_lead: [2]f32,
    gravity: [2]f32,
    light: [2]f32,
    /// How much of the shaded, lower crown is gone.
    prune: [2]f32,
    /// How far the trunk leans, and how far it bends one way, then the other,
    /// in degrees.
    lean: [2]f32,
    bend: [2]f32,

    pub const brief = "One way the species grows, from gen-ffi/src/flora.rs. Read-only: an edit does nothing";
};

const std = @import("std");

test "a habit is laid out as flora.rs writes it" {
    var lines = std.mem.tokenizeScalar(u8, @import("test_data.zig").habit_table, '\n');
    inline for (@typeInfo(Habit).@"struct".field_names) |name| {
        const at = std.fmt.comptimePrint("{s}\t{d}", .{ name, @offsetOf(Habit, name) });
        try std.testing.expectEqualStrings(at, lines.next().?);
    }
    try std.testing.expectEqual(null, lines.next());
}
