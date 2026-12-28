//! Uploading vertex arrays to the GPU, for every mesh the renderer draws.
//! The arrays belong to a Zig allocator, but `rl.unloadMesh` frees any array
//! an `rl.Mesh` still points to, so they are only lent to raylib for the
//! upload. This is the only caller of `rl.uploadMesh`.
const std = @import("std");
const rl = @import("raylib");

/// A mesh's vertex arrays, three vertices to a tri, named as in `rl.Mesh`.
/// One left null isn't uploaded, and the shader gets raylib's default for it.
pub const Attributes = struct {
    vertices: []f32,
    texcoords: ?[]f32 = null,
    texcoords2: ?[]f32 = null,
    normals: ?[]f32 = null,
    tangents: ?[]f32 = null,
    colors: ?[]u8 = null,

    /// How many numbers each vertex has in every array, as raylib reads them.
    const per_vertex = .{
        .vertices = 3,
        .texcoords = 2,
        .texcoords2 = 2,
        .normals = 3,
        .tangents = 4,
        .colors = 4,
    };
};

/// Uploads `attributes` and returns the GPU mesh, which holds only GPU
/// buffers: the caller still owns the arrays, and may free them at once.
pub fn upload(attributes: Attributes) rl.Mesh {
    const names = comptime std.meta.fieldNames(Attributes);
    const vertex_count = attributes.vertices.len / Attributes.per_vertex.vertices;
    var mesh = std.mem.zeroes(rl.Mesh);
    mesh.vertexCount = @intCast(vertex_count);
    mesh.triangleCount = @intCast(vertex_count / 3);
    inline for (names) |name| {
        // Typed as an optional, as `vertices` alone isn't one.
        const lent: ?[]std.meta.Child(@FieldType(rl.Mesh, name)) = @field(attributes, name);
        if (lent) |array| {
            std.debug.assert(array.len == vertex_count * @field(Attributes.per_vertex, name));
            @field(mesh, name) = array.ptr;
        }
    }
    rl.uploadMesh(&mesh, false);
    inline for (names) |name| @field(mesh, name) = null;
    return mesh;
}
