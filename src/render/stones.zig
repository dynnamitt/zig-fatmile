//! Stone meshes on the GPU (`core.StoneMesh`): per chunk one mesh of its
//! stones at the far level, and, while the eye is near it, one at the near
//! level. Each vertex carries its stone's centre, and each draw a range of
//! distances (`showRange`): a stone whose centre lies outside it has its
//! vertices moved outside the clip volume, so its whole tris are clipped.
//! The near mesh shows within `core.StoneMesh.near_distance` and the far one
//! from there to `far_distance`, so every stone shows at exactly one level.
//! Fogged like the terrain.
const std = @import("std");
const rl = @import("raylib");
const core = @import("core");
const glsl = @import("glsl.zig");

const vs_body =
    \\IN vec3 vertexPosition;
    \\IN vec2 vertexTexCoord;
    \\IN vec4 vertexColor;
    \\uniform mat4 mvp;
    \\uniform vec3 viewPos;
    \\uniform float fogStart;
    \\uniform float fogEnd;
    \\uniform vec2 showRange;
    \\OUT vec4 color;
    \\OUT float fog;
    \\void main() {
    \\    // By the stone's centre, so a stone shows whole or not at all.
    \\    float d = length(vertexTexCoord - viewPos.xz);
    \\    bool show = d >= showRange.x && d < showRange.y;
    \\    color = vertexColor;
    \\    fog = smoothstep(fogStart, fogEnd, length(vertexPosition.xz - viewPos.xz));
    \\    gl_Position = show ? mvp * vec4(vertexPosition, 1.0) : vec4(2.0, 2.0, 2.0, 1.0);
    \\}
;
const fs_body =
    \\IN vec4 color;
    \\IN float fog;
    \\uniform vec4 fogColor;
    \\void main() {
    \\    FRAG_COLOR = vec4(mix(color.rgb, fogColor.rgb, fog), 1.0);
    \\}
;

/// One chunk's stone meshes, culled together.
pub const Piece = struct {
    /// Round its stones.
    bounds: core.Aabb = .empty,
    /// Every stone at the far level; null for a chunk with no stones.
    far: ?rl.Mesh = null,
    /// The same stones at the near level, while the eye is near the chunk.
    near: ?rl.Mesh = null,
};

/// The stone material: raylib's default with the stone shader, and the
/// uniform locations `draw` sets. Free with `unload`.
pub const Material = struct {
    material: rl.Material,
    view_pos: c_int,
    show_range: c_int,

    /// Call after the window opens.
    pub fn load() !Material {
        const shader = try glsl.load(vs_body, fs_body);
        errdefer rl.unloadShader(shader);
        glsl.setFog(shader);
        var material = try rl.loadMaterialDefault();
        material.shader = shader;
        return .{
            .material = material,
            .view_pos = rl.getShaderLocation(shader, "viewPos"),
            .show_range = rl.getShaderLocation(shader, "showRange"),
        };
    }

    pub fn unload(m: Material) void {
        rl.unloadMaterial(m.material);
    }

    /// Shows only the stones whose centre lies `from` to `to` metres away.
    fn showRange(m: Material, from: f32, to: f32) void {
        const v: [2]f32 = .{ from, to };
        rl.setShaderValue(m.material.shader, m.show_range, &v, .vec2);
    }
};

/// Uploads `m` and returns the GPU mesh, or null if it has no vertices. The
/// CPU arrays aren't kept: the caller frees `m`.
pub fn upload(m: core.StoneMesh) ?rl.Mesh {
    if (m.vertexCount() == 0) return null;
    var mesh = std.mem.zeroes(rl.Mesh);
    mesh.vertexCount = @intCast(m.vertexCount());
    mesh.triangleCount = @intCast(m.vertexCount() / 3);
    mesh.vertices = m.positions.ptr;
    mesh.colors = m.colors.ptr;
    mesh.texcoords = m.centers.ptr;
    rl.uploadMesh(&mesh, false);
    mesh.vertices = null;
    mesh.colors = null;
    mesh.texcoords = null;
    return mesh;
}

/// Draws the `pieces` in view from `eye`: those touching `frustum` that the
/// fog doesn't wholly hide. A chunk with no near mesh shows all its stones at
/// the far level.
/// @returns {usize} how many meshes were drawn.
pub fn draw(pieces: []const Piece, frustum: core.Frustum, eye: core.Vec3, m: Material) usize {
    rl.setShaderValue(m.material.shader, m.view_pos, &eye, .vec3);
    var n: usize = 0;
    for (pieces) |p| {
        const far = p.far orelse continue;
        if (!frustum.touches(p.bounds) or core.sky.hiddenByFog(p.bounds, eye)) continue;
        const split = if (p.near) |near| split: {
            m.showRange(0, core.StoneMesh.near_distance);
            rl.drawMesh(near, m.material, rl.Matrix.identity());
            n += 1;
            break :split core.StoneMesh.near_distance;
        } else 0;
        m.showRange(split, core.StoneMesh.far_distance);
        rl.drawMesh(far, m.material, rl.Matrix.identity());
        n += 1;
    }
    return n;
}
