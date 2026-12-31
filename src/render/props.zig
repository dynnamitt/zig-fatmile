//! Prop meshes on the GPU (`core.PropMesh`): per chunk and kind of prop a
//! `Piece`, one mesh of its props at the far level and, while the eye is
//! near it, one at the near level. Each vertex carries its prop's centre,
//! and each draw a range of distances (`showRange`): a prop whose centre
//! lies outside it has its vertices moved outside the clip volume, so its
//! whole tris are clipped. The near mesh shows within the piece's
//! `near_to` and the far one from there to `far_distance`, so every prop
//! shows at exactly one level. A piece with no far mesh shows its props
//! only near (the infant shrooms). A small prop also stops at
//! `core.PropMesh.cull_per_metre` × its size, from its alpha byte. Over
//! the last `core.PropMesh.dissolve_distance` before `far_distance` a prop
//! dissolves, by ordered dithering. Fogged like the terrain. The stones carry the dig arrows (`arrows.zig`), at
//! `arrows.rock_alpha`.
const rl = @import("raylib");
const core = @import("core");
const glsl = @import("glsl.zig");
const mesh_upload = @import("mesh.zig");
const arrows = @import("arrows.zig");

const vs_body =
    \\IN vec3 vertexPosition;
    \\IN vec2 vertexTexCoord;
    \\IN vec4 vertexColor;
    \\IN vec4 vertexTangent;
    \\uniform mat4 mvp;
    \\uniform vec3 viewPos;
    \\uniform float fogStart;
    \\uniform float fogEnd;
    \\uniform vec2 showRange;
    \\uniform float sizeCull;
    \\uniform float hasCards;
    \\uniform vec2 dissolve;
    \\uniform vec2 needles;
    \\OUT vec4 color;
    \\OUT float fog;
    \\OUT float shown;
    \\OUT vec2 local;
    \\OUT float foliage;
    \\void main() {
    \\    // By the prop's centre, so a prop shows whole or not at all.
    \\    float d = length(vertexTexCoord - viewPos.xz);
    \\    // A small prop's size in alpha (core.PropMesh.Writer.prop); 1.0: none.
    \\    float to = vertexColor.a < 1.0 ? min(showRange.y, vertexColor.a * sizeCull) : showRange.y;
    \\    bool show = d >= showRange.x && d < to;
    \\    // One share for the whole prop, so all of it dissolves alike.
    \\    shown = clamp((dissolve.y - d) / (dissolve.y - dissolve.x), 0.0, 1.0);
    \\    color = vertexColor;
    \\    local = vertexPosition.xz - viewPos.xz; // for the dig arrows
    \\    fog = smoothstep(fogStart, fogEnd, length(vertexPosition.xz - viewPos.xz));
    \\    // A needle's or leaf's corner, to the side of its line as the eye sees
    \\    // it (core.PropMesh.asides); zero for all else.
    \\    vec3 p = vertexPosition;
    \\    float aside = hasCards * length(vertexTangent.xyz);
    \\    // Needles and leaf cards (core.PropMesh.asides): no ink (Ink.zig).
    \\    foliage = hasCards * step(1e-6, length(vertexTangent.xyz));
    \\    if (aside > 0.0) {
    \\        vec3 eye = viewPos - p;
    \\        // core.tree_mesh.needleWidth, for a near tuft's needles. By the
    \\        // tree's distance too, so all of it meets the far mesh as it is there,
    \\        // where the near mesh's range ends.
    \\        if (vertexTangent.w > 0.0) {
    \\            float share = clamp(max(d, length(eye)) / showRange.y, needles.x, 1.0);
    \\            aside *= share * clamp(needles.y / share - (vertexTangent.w - 1.0), 0.0, 1.0);
    \\        }
    \\        vec3 side = cross(vertexTangent.xyz, eye);
    \\        p += side * (aside / max(length(side), 1e-6));
    \\    }
    \\    gl_Position = show ? mvp * vec4(p, 1.0) : vec4(2.0, 2.0, 2.0, 1.0);
    \\}
;
const fs_body =
    \\IN vec4 color;
    \\IN float fog;
    \\IN float shown;
    \\IN vec2 local;
    \\IN float foliage;
    \\uniform vec4 fogColor;
    \\uniform float markFoliage;
    \\// A pixel's rank in a 2 by 2 Bayer matrix, in quarters.
    \\float bayer2(vec2 p) {
    \\    p = mod(floor(p), 2.0);
    \\    return fract(p.x * 0.5 + p.y * 0.75);
    \\}
    \\// The same in an 8 by 8 one, in 64ths: ordered dithering, below 1.
    \\float bayer8(vec2 p) {
    \\    return bayer2(p) + bayer2(p * 0.5) * 0.25 + bayer2(p * 0.25) * 0.0625;
    \\}
    \\
;
const fs_main =
    \\void main() {
    \\    if (shown < 1.0 && bayer8(gl_FragCoord.xy) >= shown) discard;
    \\    // Alpha 0 marks foliage for the ink pass, while it runs (setFoliageMark).
    \\    FRAG_COLOR = vec4(mix(arrows(color.rgb, local), fogColor.rgb, fog), 1.0 - markFoliage * step(1e-6, foliage));
    \\}
;

/// One chunk's meshes of one kind of prop, culled together.
pub const Piece = struct {
    /// Round all its props, built into a mesh or not; empty if it has none.
    bounds: core.Aabb = .empty,
    /// Its props at the far level; null if they're only drawn near.
    far: ?rl.Mesh = null,
    /// Its props at the near level, while the eye is within `near_to` of it.
    near: ?rl.Mesh = null,
    /// How far from the eye the near mesh shows; null for props with one level.
    near_to: ?f32 = core.PropMesh.near_distance,

    /// Frees its meshes.
    pub fn unload(p: Piece) void {
        inline for (.{ p.far, p.near }) |m| if (m) |mesh| rl.unloadMesh(mesh);
    }
};

/// The prop material: raylib's default with the prop shader, and the
/// uniform locations `draw` sets. Free with `unload`.
pub const Material = struct {
    material: rl.Material,
    view_pos: c_int,
    show_range: c_int,
    has_cards: c_int,
    needles: c_int,
    mark_foliage: c_int,
    arrows: arrows.Locs,

    /// Call after the window opens.
    pub fn load() !Material {
        const shader = try glsl.load(vs_body, fs_body ++ arrows.fs ++ fs_main);
        errdefer rl.unloadShader(shader);
        glsl.setFog(shader);
        // Alpha 1.0 is 255, and the writer stores size / max_size × 254.
        glsl.setFloat(shader, "sizeCull", core.PropMesh.cull_per_metre * core.PropMesh.max_size * 255.0 / 254.0);
        const gone = core.PropMesh.far_distance;
        const dissolve: [2]f32 = .{ gone - core.PropMesh.dissolve_distance, gone };
        rl.setShaderValue(shader, rl.getShaderLocation(shader, "dissolve"), &dissolve, .vec2);
        var material = try rl.loadMaterialDefault();
        material.shader = shader;
        const m: Material = .{
            .material = material,
            .view_pos = rl.getShaderLocation(shader, "viewPos"),
            .show_range = rl.getShaderLocation(shader, "showRange"),
            .has_cards = rl.getShaderLocation(shader, "hasCards"),
            .needles = rl.getShaderLocation(shader, "needles"),
            .mark_foliage = rl.getShaderLocation(shader, "markFoliage"),
            .arrows = .load(shader, arrows.rock_alpha),
        };
        m.setNeedles(.near);
        return m;
    }

    /// Sets the needles' widths up close for trees whose near meshes are at
    /// level `lod` (`core.tree_mesh.needleWidth`).
    pub fn setNeedles(m: Material, lod: core.tree_mesh.Lod) void {
        const v: [2]f32 = .{ core.tree_mesh.leastWidth(lod), core.tree_mesh.far_needles };
        rl.setShaderValue(m.material.shader, m.needles, &v, .vec2);
    }

    /// Whether foliage writes alpha 0, for the ink pass (`Ink.zig`). Only
    /// while colour blending is off, or the foliage would vanish.
    pub fn setFoliageMark(m: Material, on: bool) void {
        const v: f32 = if (on) 1 else 0;
        rl.setShaderValue(m.material.shader, m.mark_foliage, &v, .float);
    }

    pub fn unload(m: Material) void {
        rl.unloadMaterial(m.material);
    }

    /// Shows only the props whose centre lies `from` to `to` metres away.
    fn showRange(m: Material, from: f32, to: f32) void {
        const v: [2]f32 = .{ from, to };
        rl.setShaderValue(m.material.shader, m.show_range, &v, .vec2);
    }

    /// Whether `mesh` has cards to turn to the eye (`core.PropMesh.asides`).
    fn hasCards(m: Material, mesh: rl.Mesh) void {
        const v: f32 = if (mesh.vboId[rl.gl.rl_default_shader_attrib_location_tangent] != 0) 1 else 0;
        rl.setShaderValue(m.material.shader, m.has_cards, &v, .float);
    }
};

/// Uploads `m`, which the caller still owns (`mesh.zig`).
/// @returns {?rl.Mesh} the GPU mesh, or null if `m` has no vertices.
pub fn upload(m: core.PropMesh) ?rl.Mesh {
    if (m.vertexCount() == 0) return null;
    return mesh_upload.upload(.{
        .vertices = m.positions,
        .colors = m.colors,
        .texcoords = m.centers,
        // Without any, raylib feeds the shader a made-up one: see `hasCards`.
        .tangents = if (m.asides.len > 0) m.asides else null,
    });
}

/// Draws the `pieces` in view from `eye`: those touching `frustum` that the
/// fog doesn't wholly hide. A chunk with no near mesh shows all its props at
/// the far level.
/// @param face {?core.dig.Face} the face whose dig arrows lie over these props
///   (`arrows.set`): for the stones, null for the shrooms.
/// @returns {usize} how many meshes were drawn.
pub fn draw(pieces: []const Piece, frustum: core.Frustum, eye: core.Vec3, m: Material, face: ?core.dig.Face) usize {
    rl.setShaderValue(m.material.shader, m.view_pos, &eye, .vec3);
    arrows.set(m.material.shader, m.arrows, eye, face);
    var n: usize = 0;
    for (pieces) |p| {
        if (p.far == null and p.near == null) continue;
        if (!frustum.touches(p.bounds) or core.sky.hiddenByFog(p.bounds, eye)) continue;
        const near_to = p.near_to orelse 0;
        const split: f32 = if (p.near != null) near_to else 0;
        const draws = [_]struct { ?rl.Mesh, f32, f32 }{
            .{ p.near, 0, near_to },
            .{ p.far, split, core.PropMesh.far_distance },
        };
        for (draws) |d| {
            const mesh = d[0] orelse continue;
            m.showRange(d[1], d[2]);
            m.hasCards(mesh);
            rl.drawMesh(mesh, m.material, rl.Matrix.identity());
            n += 1;
        }
    }
    return n;
}
