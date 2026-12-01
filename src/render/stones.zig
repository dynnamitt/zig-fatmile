//! Stone meshes on the GPU (`core.StoneMesh`): per chunk one mesh of its
//! stones at the far level, and, while the eye is near it, one at the near
//! level. Each vertex carries its stone's centre, so the shader shows every
//! stone at exactly one level by its own distance (`core.StoneMesh.showsNear`):
//! a stone on the wrong side of the split has its vertices moved outside the
//! clip volume, so its whole tris are clipped, and nothing is drawn twice.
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
    \\uniform float nearDistance;
    \\uniform float farDistance;
    \\uniform float nearLevel;
    \\OUT vec4 color;
    \\OUT float fog;
    \\void main() {
    \\    // core.StoneMesh.showsNear, by the stone's centre, so a stone
    \\    // shows whole at one level.
    \\    float d = length(vertexTexCoord - viewPos.xz);
    \\    bool isNear = d < nearDistance;
    \\    bool show = nearLevel > 0.5 ? isNear : (!isNear && d < farDistance);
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
    near_distance: c_int,
    near_level: c_int,

    /// Call after the window opens.
    pub fn load() !Material {
        const shader = try glsl.load(vs_body, fs_body);
        errdefer rl.unloadShader(shader);
        glsl.setFloat(shader, "fogStart", core.sky.fog_start);
        glsl.setFloat(shader, "fogEnd", core.sky.fog_end);
        glsl.setColor(shader, "fogColor", core.palette.sky_horizon);
        glsl.setFloat(shader, "farDistance", core.StoneMesh.far_distance);
        var material = try rl.loadMaterialDefault();
        material.shader = shader;
        return .{
            .material = material,
            .view_pos = rl.getShaderLocation(shader, "viewPos"),
            .near_distance = rl.getShaderLocation(shader, "nearDistance"),
            .near_level = rl.getShaderLocation(shader, "nearLevel"),
        };
    }

    pub fn unload(m: Material) void {
        rl.unloadMaterial(m.material);
    }

    fn set(m: Material, loc: c_int, v: f32) void {
        rl.setShaderValue(m.material.shader, loc, &v, .float);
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
        if (p.near) |near| {
            m.set(m.near_level, 1);
            m.set(m.near_distance, core.StoneMesh.near_distance);
            rl.drawMesh(near, m.material, rl.Matrix.identity());
            n += 1;
        }
        m.set(m.near_level, 0);
        m.set(m.near_distance, if (p.near != null) core.StoneMesh.near_distance else 0);
        rl.drawMesh(far, m.material, rl.Matrix.identity());
        n += 1;
    }
    return n;
}
