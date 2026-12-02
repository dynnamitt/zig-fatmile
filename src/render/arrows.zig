//! The dig arrows: `>>>` chevrons moving as a belt along the gap quads from
//! the cell under the shovel to its targets (`core.dig.gaps`), while it can
//! be dug. Drawn by the terrain shader and, stronger, over the stones (which
//! the dig clears) by the prop shader: both splice in `fs` and call
//! `arrows(local)`, `local` being the fragment's world xz minus the eye's.
const std = @import("std");
const rl = @import("raylib");
const core = @import("core");
const glsl = @import("glsl.zig");

/// A belt `width` of the quad's width, down its middle, of `chevrons`
/// chevrons, each `duty` of its period; the tip leads the belt's sides by
/// `lean` × the quad's length; the belt moves `rate` periods a second.
const width: f32 = 0.8;
const chevrons: f32 = 3;
const duty: f32 = 0.5;
const lean: f32 = 0.25;
const rate: f64 = 1.5;
/// A chevron is `shade` × the colour under it, blended over it by the
/// surface's alpha: `ground_alpha` on the terrain (× 0.7), `rock_alpha` on
/// the stones (× 0.46), so it still reads over a rock.
const shade: f32 = 0.4;
pub const ground_alpha: f32 = 0.5;
pub const rock_alpha: f32 = 0.9;
/// At most one arrow per neighbour (`core.dig.Dig.toward`).
pub const max = 6;

/// The fragment shader's part: its uniforms and `float arrows(vec2 local)`,
/// the colour factor there (1 off the arrows).
pub const fs = std.fmt.comptimePrint(
    \\// core.dig.Gap, relative to the eye: from.xz, to.xz; half_from, half_to.
    \\uniform vec4 arrowEnds[{[n]d}];
    \\uniform vec2 arrowHalves[{[n]d}];
    \\uniform float arrowCount;
    \\uniform float arrowPhase;
    \\uniform float arrowAlpha;
    \\float arrows(vec2 local) {{
    \\    for (int i = 0; i < {[n]d}; i++) {{
    \\        if (float(i) >= arrowCount) break;
    \\        vec2 a = arrowEnds[i].xy;
    \\        vec2 ab = arrowEnds[i].zw - a;
    \\        float len = length(ab);
    \\        vec2 dir = ab / len;
    \\        vec2 d = local - a;
    \\        float u = dot(d, dir) / len; // 0 at the dug cell, 1 at the target
    \\        float w = {[width]d:.3} * mix(arrowHalves[i].x, arrowHalves[i].y, u);
    \\        float x = abs(dir.x * d.y - dir.y * d.x) / w; // 0 mid-quad, 1 at the belt's side
    \\        if (u < 0.0 || u > 1.0 || x > 1.0) continue;
    \\        float f = fract({[chevrons]d:.3} * (u + {[lean]d:.3} * x) - arrowPhase);
    \\        if (f < {[duty]d:.3}) return mix(1.0, {[shade]d:.3}, arrowAlpha);
    \\    }}
    \\    return 1.0;
    \\}}
    \\
, .{ .n = max, .chevrons = chevrons, .lean = lean, .duty = duty, .shade = shade, .width = width });

/// Sets the surface's alpha (`ground_alpha`, `rock_alpha`) on a shader
/// with `fs`, once at load.
pub fn setAlpha(shader: rl.Shader, alpha: f32) void {
    glsl.setFloat(shader, "arrowAlpha", alpha);
}

/// Sets the arrows' uniforms on a shader with `fs`: `gaps` relative to
/// `eye` (none: no arrows), and the belt's phase, worked out on the CPU in
/// f64, as fragments may be mediump.
/// @param gaps {[]const core.dig.Gap} at most `max`.
pub fn set(shader: rl.Shader, eye: core.Vec3, gaps: []const core.dig.Gap) void {
    std.debug.assert(gaps.len <= max);
    var ends: [max][4]f32 = undefined;
    var halves: [max][2]f32 = undefined;
    for (gaps, ends[0..gaps.len], halves[0..gaps.len]) |g, *e, *h| {
        e.* = .{ g.from.x - eye.x, g.from.z - eye.z, g.to.x - eye.x, g.to.z - eye.z };
        h.* = .{ g.half_from, g.half_to };
    }
    if (gaps.len > 0) {
        const n: i32 = @intCast(gaps.len);
        rl.setShaderValueV(shader, rl.getShaderLocation(shader, "arrowEnds"), &ends, .vec4, n);
        rl.setShaderValueV(shader, rl.getShaderLocation(shader, "arrowHalves"), &halves, .vec2, n);
    }
    glsl.setFloat(shader, "arrowCount", @floatFromInt(gaps.len));
    glsl.setFloat(shader, "arrowPhase", @floatCast(@mod(rl.getTime() * rate, 1.0)));
}
