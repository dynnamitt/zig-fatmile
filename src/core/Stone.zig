//! One stone in the world: its shape and mineral (`rock`) and where it lies, on
//! a part of the terrain (a hex top, gap quad or junction, `Part`), its axis
//! the part's normal. `stones` places them; `stone_mesh` builds their meshes.
const rock = @import("rock");
const Hex = @import("Hex.zig");
const Vec3 = @import("geom").Vec3;
const Stone = @This();

form: rock.Form,
mineral: rock.minerals.Kind,
/// The cell owning the part the stone lies on.
cell: Hex,
/// That part's index in the cell (`Part.of`).
part: u8,
/// The base's centre, on the part.
center: Vec3,
/// Clear ground the stone keeps round it, in metres: another stone of its
/// part keeps both reaches plus the larger of their margins away.
margin: f32,

/// How far along a ray the stone is first met (`rock.Form.hitAlong`).
pub fn hitAlong(s: Stone, origin: Vec3, dir: Vec3) ?f32 {
    return s.form.hitAlong(s.center, origin, dir);
}

/// A stone on level ground at `center`, its base a regular hexagon with a
/// corner towards +x: for tests elsewhere that need one of a given shape.
pub fn forTest(center: Vec3, reach: f32, height: f32) Stone {
    return .{ .form = .forTest(reach, height), .mineral = .basalt, .cell = .zero, .part = 0, .center = center, .margin = 0 };
}
