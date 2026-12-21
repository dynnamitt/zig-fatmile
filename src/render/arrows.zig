//! The dig arrows: on the face of the cell under the shovel, one `>` in each
//! face tri that borders the gap quad to a target (`core.dig.faceTris`),
//! while the cell can be dug. It fades in, slides out towards the quad and
//! fades out before it reaches the tri's edge, then starts over. Its sides
//! run parallel to the tri's long edges, so it widens on its way, and stays
//! whole all the way, never cut by the tri's sides. Its middle
//! glows as aligned ground does (`terrain.alignedGlow`), in a wide outline
//! of the ground's own colour, darker. Drawn by the terrain
//! shader and, stronger, over the stones (which the dig clears) by the prop
//! shader: both splice in `fs` and call `arrows(base, local)`, `local` being the
//! fragment's world xz minus the eye's.
const std = @import("std");
const rl = @import("raylib");
const core = @import("core");
const glsl = @import("glsl.zig");
const terrain = @import("terrain.zig");

/// Clear ground between the arrow's sides and the tri's long edges (centre
/// to corner), along the outer edge, as a fraction of half that edge.
const pad: f32 = 0.08;
/// Its shape, in fractions of the tri's height (centre to edge): how far
/// its front falls back per half outer edge to the side, and how thick it
/// is along its way.
const lean: f32 = 0.3;
const thick: f32 = 0.16;
/// Where its tip starts and ends, 0 the face's centre, 1 the outer edge. At
/// the end it's as far from that edge as its sides are from the long ones
/// (the face is a regular hexagon).
const tip_from: f32 = 0.4;
const tip_to: f32 = 1 - pad / 2;
/// Runs a second, each one arrow from fade-in to fade-out.
const rate: f64 = 0.9;
/// How much of a run each fade takes.
const fade: f32 = 0.15;
/// The outline's width on each side, as a fraction of the arrow's own
/// thickness, square to its front: 0.4 leaves the glowing middle 0.2.
const outline: f32 = 0.4;
/// The outline is `shade` × the colour under it, blended over it by the
/// surface's alpha: `ground_alpha` on the terrain (× 0.7), `rock_alpha` on
/// the stones (× 0.58), so it still reads over a rock.
const shade: f32 = 0.4;
pub const ground_alpha: f32 = 0.5;
pub const rock_alpha: f32 = 0.7;
/// At most one arrow per neighbour.
const max = core.dig.max_face_tris;

comptime {
    // It moves outwards, starts wholly past the centre and never leaves its tri.
    std.debug.assert(tip_from > thick + pad and tip_from < tip_to and tip_to <= 1);
}

/// The cosine of the angle the arrow's front makes with the outer edge: a
/// distance along its way × this is one square to its front. The tri is
/// equilateral, so half its outer edge is its height / √3.
const front_cos: f32 = 1 / @sqrt(1 + 3 * lean * lean);

/// The fragment shader's part: its uniforms and `vec3 arrows(vec3 base,
/// vec2 local)`, the colour there over `base` (`base` itself off the arrows).
pub const fs = std.fmt.comptimePrint(
    \\// core.dig.FaceTri, relative to the eye: centre.xz, edge.xz; half.
    \\uniform vec4 arrowEnds[{[n]d}];
    \\uniform float arrowHalves[{[n]d}];
    \\uniform float arrowCount;
    \\// Its tip, 0 at the centre and 1 at the edge, and how far it's faded in.
    \\uniform vec2 arrowRun;
    \\uniform float arrowAlpha;
    \\uniform float arrowGlow;
    \\// A circle round them all: centre xz, radius squared.
    \\uniform vec3 arrowBound;
    \\vec3 arrows(vec3 base, vec2 local) {{
    \\    vec2 o = local - arrowBound.xy;
    \\    if (dot(o, o) > arrowBound.z) return base; // most fragments
    \\    for (int i = 0; i < {[n]d}; i++) {{
    \\        if (float(i) >= arrowCount) break;
    \\        vec2 a = arrowEnds[i].xy;
    \\        vec2 ab = arrowEnds[i].zw - a;
    \\        float len = length(ab);
    \\        vec2 dir = ab / len;
    \\        vec2 d = local - a;
    \\        float u = dot(d, dir) / len; // 0 at the centre, 1 at the edge
    \\        float x = abs(dir.x * d.y - dir.y * d.x) / arrowHalves[i]; // 0 its middle; the tri's sides are at x = u
    \\        float behind = arrowRun.x - {[lean]d:.3} * x - u; // its front edge
    \\        if (x > u - {[pad]d:.3} || behind < 0.0 || behind > {[thick]d:.3}) continue;
    \\        // How far inside its outline, in tri heights: from its front, its back and its sides (30 degrees off its way).
    \\        float inside = min(min(behind, {[thick]d:.3} - behind) * {[front_cos]d:.4}, (u - {[pad]d:.3} - x) * 0.5);
    \\        if (inside < {[line]d:.4}) return base * mix(1.0, {[shade]d:.3}, arrowAlpha * arrowRun.y);
    \\        return base * mix(1.0, arrowGlow, arrowRun.y);
    \\    }}
    \\    return base;
    \\}}
    \\
, .{ .n = max, .lean = lean, .thick = thick, .shade = shade, .pad = pad, .front_cos = front_cos, .line = outline * thick * front_cos });

/// A shader's arrow uniform locations, looked up once at load.
pub const Locs = struct {
    ends: i32,
    halves: i32,
    count: i32,
    run: i32,
    glow: i32,
    bound: i32,

    /// Looks them up in a shader with `fs`, and sets its surface's alpha.
    /// @param shader {rl.Shader} a shader whose fragment part holds `fs`.
    /// @param alpha {f32} `ground_alpha` or `rock_alpha`.
    /// @returns {Locs} the locations, for `set`.
    pub fn load(shader: rl.Shader, alpha: f32) Locs {
        glsl.setFloat(shader, "arrowAlpha", alpha);
        return .{
            .ends = rl.getShaderLocation(shader, "arrowEnds"),
            .halves = rl.getShaderLocation(shader, "arrowHalves"),
            .count = rl.getShaderLocation(shader, "arrowCount"),
            .run = rl.getShaderLocation(shader, "arrowRun"),
            .glow = rl.getShaderLocation(shader, "arrowGlow"),
            .bound = rl.getShaderLocation(shader, "arrowBound"),
        };
    }
};

/// Where the arrow is `phase` (0..1) of the way through a run.
/// @returns {[2]f32} its tip (`tip_from` to `tip_to`) and how far it's
///   faded in (0 at both ends of the run).
fn run(phase: f32) [2]f32 {
    return .{ std.math.lerp(tip_from, tip_to, phase), @min(1, @min(phase, 1 - phase) / fade) };
}

/// Sets the arrows' uniforms: the face tris relative to the eye (none: no
/// arrows, and only the count is set), the circle round them
/// (`core.dig.bound`), where the arrow is in its run, and its glow.
/// @param shader {rl.Shader} a shader whose fragment part holds `fs`.
/// @param locs {Locs} its locations (`Locs.load`).
/// @param eye {core.Vec3} the eye, which the uniforms are relative to.
/// @param tris {[]const core.dig.FaceTri} at most `core.dig.max_face_tris`.
pub fn set(shader: rl.Shader, locs: Locs, eye: core.Vec3, tris: []const core.dig.FaceTri) void {
    std.debug.assert(tris.len <= max);
    const count: f32 = @floatFromInt(tris.len);
    rl.setShaderValue(shader, locs.count, &count, .float);
    if (tris.len == 0) return;
    var ends: [max][4]f32 = undefined;
    var halves: [max]f32 = undefined;
    for (tris, ends[0..tris.len], halves[0..tris.len]) |t, *e, *h| {
        e.* = .{ t.centre.x - eye.x, t.centre.z - eye.z, t.edge.x - eye.x, t.edge.z - eye.z };
        h.* = t.half;
    }
    const b = core.dig.bound(tris);
    const bound: [3]f32 = .{ b.x - eye.x, b.z - eye.z, b.radius * b.radius };
    const n: i32 = @intCast(tris.len);
    rl.setShaderValueV(shader, locs.ends, &ends, .vec4, n);
    rl.setShaderValueV(shader, locs.halves, &halves, .float, n);
    rl.setShaderValue(shader, locs.bound, &bound, .vec3);
    const now = run(glsl.phase(rate));
    rl.setShaderValue(shader, locs.run, &now, .vec2);
    const glow = terrain.alignedGlow();
    rl.setShaderValue(shader, locs.glow, &glow, .float);
}
