//! Chunk meshes on the GPU: per chunk its own mesh, uploaded once, and one
//! mesh of the seams it draws; frustum culling; and the terrain shader. The
//! shader draws the baked vertex colours and paints the partition lines
//! along all four edges of every gap quad, inside it, from the per-vertex
//! edge distances in `core.ChunkMesh.rims` and `.bridges`: on the surface,
//! so they can't float above the ground, and the faces stay clean. Aligned
//! gap quads and junctions (the colour's alpha byte, `core.ChunkMesh.colors`) glow brighter and
//! pulse. Lines are blended over the ground by `line_alpha`. While the shovel
//! can dig, the dig arrows (`arrows.zig`) run over the dug cell's face towards
//! its targets. Then it
//! fades everything into the horizon haze by distance (`core.sky.fog`).
const std = @import("std");
const rl = @import("raylib");
const core = @import("core");
const glsl = @import("glsl.zig");
const arrows = @import("arrows.zig");

/// Line width in metres, measured into the gap quad from its edges. Far away
/// the shader widens it to `min_line_px` pixels, so distant lines don't break
/// up; its edge is blended over one pixel.
const line_width: f32 = 0.05;
const min_line_px: f32 = 1.0;
/// Line colour by height: `palette.line` in the valleys, blending to
/// `palette.line_high` on the ridges. The blend runs over the band of heights
/// the noise mostly yields, as fractions of `core.world.max_height`.
const line_blend_from: f32 = 0.2;
const line_blend_to: f32 = 0.8;
/// How much a line covers the ground under it: 1 paints it solid, less lets
/// the ground's colour show through.
const line_alpha: f32 = 0.36;
/// Aligned tris' colour × `1 + aligned_bright + aligned_pulse * sin(tau *
/// aligned_rate * t)`, `aligned_rate` in Hz; the lines over them stay.
const aligned_bright: f32 = 0.25;
const aligned_pulse: f32 = 0.15;
const aligned_rate: f64 = 1.0;

const vs_body =
    \\IN vec3 vertexPosition;
    \\IN vec2 vertexTexCoord;
    \\IN vec2 vertexTexCoord2;
    \\IN vec4 vertexColor;
    \\uniform mat4 mvp;
    \\uniform vec3 viewPos;
    \\uniform float fogStart;
    \\uniform float fogEnd;
    \\OUT vec4 color;
    \\OUT vec2 rims;
    \\OUT vec2 bridges;
    \\OUT float height;
    \\OUT float fog;
    \\OUT vec2 local;
    \\void main() {
    \\    color = vertexColor;
    \\    rims = vertexTexCoord;
    \\    bridges = vertexTexCoord2;
    \\    height = vertexPosition.y;
    \\    local = vertexPosition.xz - viewPos.xz; // small near the eye: fine in mediump
    \\    // core.sky.fog, per vertex: world positions need the vertex
    \\    // shader's full precision (fragments may be mediump).
    \\    fog = smoothstep(fogStart, fogEnd, length(vertexPosition.xz - viewPos.xz));
    \\    gl_Position = mvp * vec4(vertexPosition, 1.0);
    \\}
;
const fs_body =
    \\IN vec4 color;
    \\IN vec2 rims;
    \\IN vec2 bridges;
    \\IN float height;
    \\IN float fog;
    \\IN vec2 local;
    \\uniform vec4 fogColor;
    \\uniform float alignedGlow;
    \\uniform float lineWidth;
    \\uniform float minLinePx;
    \\uniform vec4 lineColor;
    \\uniform vec4 lineColorHigh;
    \\uniform float lineBlendFrom;
    \\uniform float lineBlendTo;
    \\uniform float lineAlpha;
    \\
;
const fs_main =
    \\void main() {
    \\    float d = min(min(rims.x, rims.y), min(bridges.x, bridges.y));
    \\    float px = fwidth(d);
    \\    float width = max(lineWidth, px * minLinePx);
    \\    float up = smoothstep(lineBlendFrom, lineBlendTo, height);
    \\    vec4 line = mix(lineColor, lineColorHigh, up);
    \\    // Alpha is the aligned flag (core.ChunkMesh.colors): 0 aligned, 1 plain.
    \\    vec3 base = arrows(color.rgb * mix(alignedGlow, 1.0, color.a), local);
    \\    // Over the unglowing colour, so the lines over aligned tris stay.
    \\    vec3 over = mix(color.rgb, line.rgb, lineAlpha);
    \\    vec3 lit = mix(over, base, smoothstep(width - px, width, d));
    \\    FRAG_COLOR = vec4(mix(lit, fogColor.rgb, fog), 1.0);
    \\}
;

/// Uploads `m` and returns the GPU mesh. The CPU arrays aren't kept: the
/// caller frees `m` (raylib's `unloadMesh` then frees only GPU buffers).
pub fn upload(m: core.ChunkMesh) rl.Mesh {
    var mesh = std.mem.zeroes(rl.Mesh);
    mesh.vertexCount = @intCast(m.vertexCount());
    mesh.triangleCount = @intCast(m.vertexCount() / 3);
    mesh.vertices = m.positions.ptr;
    mesh.colors = m.colors.ptr;
    mesh.texcoords = m.rims.ptr;
    mesh.texcoords2 = m.bridges.ptr;
    rl.uploadMesh(&mesh, false);
    mesh.vertices = null;
    mesh.colors = null;
    mesh.texcoords = null;
    mesh.texcoords2 = null;
    return mesh;
}

/// The terrain material: raylib's default with the terrain shader, and its
/// arrow uniform locations. Free with `unload`.
pub const Material = struct {
    material: rl.Material,
    arrows: arrows.Locs,

    /// Frees the material and its shader.
    pub fn unload(m: Material) void {
        rl.unloadMaterial(m.material);
    }
};

/// Loads the terrain material. Call after the window opens.
/// @returns {Material} the material; see `glsl.load` for its errors.
pub fn loadMaterial() !Material {
    const shader = try glsl.load(vs_body, fs_body ++ arrows.fs ++ fs_main);
    errdefer rl.unloadShader(shader);
    // raylib's slot for a camera-position uniform. raylib doesn't fill it;
    // it keeps the location, so `draw` needn't look it up every frame.
    shader.locs[view_pos_slot] = rl.getShaderLocation(shader, "viewPos");
    shader.locs[glow_slot] = rl.getShaderLocation(shader, "alignedGlow"); // a slot drawMesh never sets
    glsl.setFog(shader);
    glsl.setFloat(shader, "lineWidth", line_width);
    glsl.setFloat(shader, "minLinePx", min_line_px);
    glsl.setColor(shader, "lineColor", core.palette.line);
    glsl.setColor(shader, "lineColorHigh", core.palette.line_high);
    glsl.setFloat(shader, "lineBlendFrom", line_blend_from * core.world.max_height);
    glsl.setFloat(shader, "lineBlendTo", line_blend_to * core.world.max_height);
    glsl.setFloat(shader, "lineAlpha", line_alpha);
    const locs: arrows.Locs = .load(shader, arrows.ground_alpha);

    var material = try rl.loadMaterialDefault();
    material.shader = shader;
    return .{ .material = material, .arrows = locs };
}

const view_pos_slot = @backingInt(rl.ShaderLocationIndex.vector_view);
const glow_slot = @backingInt(rl.ShaderLocationIndex.color_ambient);

/// One chunk to draw: its own mesh and the seams it draws, culled together.
pub const Piece = struct {
    /// Round both meshes.
    bounds: core.Aabb,
    own: rl.Mesh,
    seams: ?rl.Mesh,
};

/// The frustum of view-projection matrix `m` (from `glsl.viewProj`).
pub fn frustumOf(m: rl.Matrix) core.Frustum {
    return .fromMatrix(.{
        .{ m.m0, m.m4, m.m8, m.m12 },
        .{ m.m1, m.m5, m.m9, m.m13 },
        .{ m.m2, m.m6, m.m10, m.m14 },
        .{ m.m3, m.m7, m.m11, m.m15 },
    });
}

/// How much brighter aligned ground is now (the dig arrows' middle too).
/// @returns {f32} the factor on its colour, pulsing round `1 + aligned_bright`.
pub fn alignedGlow() f32 {
    return 1 + aligned_bright + aligned_pulse * @sin(std.math.tau * glsl.phase(aligned_rate));
}

/// Draws the `pieces` in view from `eye` (vertex colours, world-space
/// vertices) with `terrain_material`: those that touch `frustum` and that the fog
/// doesn't wholly hide (`core.sky.hiddenByFog`).
/// @param face_tris {[]const core.dig.FaceTri} the face tris to draw dig arrows on
///   (`arrows.set`); none when the shovel can't dig.
/// @returns {usize} how many meshes were drawn.
pub fn draw(pieces: []const Piece, frustum: core.Frustum, eye: core.Vec3, terrain_material: Material, face_tris: []const core.dig.FaceTri) usize {
    const material = terrain_material.material;
    rl.setShaderValue(material.shader, material.shader.locs[view_pos_slot], &eye, .vec3); // for the fog
    arrows.set(material.shader, terrain_material.arrows, eye, face_tris);
    const glow = alignedGlow();
    rl.setShaderValue(material.shader, material.shader.locs[glow_slot], &glow, .float);
    var n: usize = 0;
    for (pieces) |p| {
        if (!frustum.touches(p.bounds) or core.sky.hiddenByFog(p.bounds, eye)) continue;
        rl.drawMesh(p.own, material, rl.Matrix.identity());
        n += 1;
        if (p.seams) |m| {
            rl.drawMesh(m, material, rl.Matrix.identity());
            n += 1;
        }
    }
    return n;
}
