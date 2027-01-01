//! The black outline round the prop in focus (`game.focus`), as wide on
//! screen at any distance, in one of two looks (`Look`):
//!
//! - `hull`: its inverted hull (`core.Hull`), grown on the GPU, with only
//!   the faces turned away from the eye drawn. It also lines the edges where
//!   one part of the prop stands in front of another (a cap over its stem).
//! - `sticker`: a flat border round the silhouette alone (`core.Sticker`),
//!   worked out every frame, and the prop drawn again over it.
//!
//! Its meshes are remade when the focus moves. No fog: focus never reaches
//! that far.
const std = @import("std");
const rl = @import("raylib");
const ecs = @import("zflecs");
const core = @import("core");
const game = @import("game");
const glsl = @import("glsl.zig");
const mesh_upload = @import("mesh.zig");
const props = @import("props.zig");

comptime {
    std.debug.assert(game.player.Tuning.ranges.reach[1] < core.sky.fog_start);
}

/// The sticker is cut this many times the near plane's distance from the
/// eye, so the GPU doesn't clip its corners.
const near_margin: f32 = 1.1;
/// The outline's width, as a fraction of the distance to it, in the view's
/// direction: about 3 px in a window 900 px high.
const width: f32 = 0.005;

const vs =
    \\IN vec3 vertexPosition;
    \\IN vec3 vertexNormal;
    \\uniform mat4 mvp;
    \\uniform float width;
    \\void main() {
    \\    // w is the distance along the view, which the projection divides by.
    \\    float w = (mvp * vec4(vertexPosition, 1.0)).w;
    \\    gl_Position = mvp * vec4(vertexPosition + vertexNormal * width * w, 1.0);
    \\}
;
const fs =
    \\uniform vec4 lineColor;
    \\void main() {
    \\    FRAG_COLOR = lineColor;
    \\}
;

pub const Look = enum {
    hull,
    sticker,

    /// The other one.
    pub fn next(l: Look) Look {
        return if (l == .hull) .sticker else .hull;
    }
};

/// What a look draws the outline of one prop from.
const Shape = union(Look) {
    hull: rl.Mesh,
    sticker: struct {
        /// Its mesh on the CPU, projected every frame.
        sticker: core.Sticker,
        /// The same on the GPU, drawn over the border.
        piece: props.Piece,
    },
};

pub const Outline = struct {
    gpa: std.mem.Allocator,
    /// The inverted hull's.
    material: rl.Material,
    /// Change it freely: `update` remakes the shape.
    look: Look = .sticker,
    /// Its colour (0xRRGGBBAA), by the style `update` was last given.
    color: u32 = core.palette.focus_outline,
    /// The hull shader's `lineColor`.
    line_color: c_int,
    /// The shape and the prop it was made for.
    made: ?struct { entity: ecs.entity_t, shape: Shape } = null,

    /// Call after the window opens; free with `unload`.
    pub fn load(gpa: std.mem.Allocator) !Outline {
        const shader = try glsl.load(vs, fs);
        errdefer rl.unloadShader(shader);
        glsl.setFloat(shader, "width", width);
        var material = try rl.loadMaterialDefault();
        material.shader = shader;
        return .{ .gpa = gpa, .material = material, .line_color = rl.getShaderLocation(shader, "lineColor") };
    }

    pub fn unload(o: *Outline) void {
        o.clear();
        rl.unloadMaterial(o.material);
    }

    /// Frees the shape.
    fn clear(o: *Outline) void {
        if (o.made) |m| switch (m.shape) {
            .hull => |mesh| rl.unloadMesh(mesh),
            .sticker => |s| {
                s.piece.unload();
                s.sticker.deinit(o.gpa);
            },
        };
        o.made = null;
    }

    /// Makes the shape of the prop in focus in `world`, if that or the look
    /// changed. Out of memory, it has no outline until a retry next frame
    /// works. Its colour is cream in the toon look, else black.
    /// @param style {core.ChunkMesh.Style} how the prop itself is lit.
    pub fn update(o: *Outline, world: *ecs.world_t, style: core.ChunkMesh.Style) void {
        o.color = if (style.toon) core.palette.focus_outline_toon else core.palette.focus_outline;
        const now = game.focus.get(world);
        if (o.made) |m| if (now == m.entity and m.shape == o.look) return;
        o.clear();
        const e = now orelse return;
        const shape = (if (ecs.get(world, e, core.Stone)) |s|
            o.shapeOf(s.*, style)
        else if (ecs.get(world, e, core.Shroom)) |s|
            o.shapeOf(s.*, style)
        else
            return) catch return;
        o.made = .{ .entity = e, .shape = shape };
    }

    fn shapeOf(o: *const Outline, prop: anytype, style: core.ChunkMesh.Style) error{OutOfMemory}!Shape {
        switch (o.look) {
            .hull => {
                const hull: core.Hull = try .of(o.gpa, prop);
                defer hull.deinit(o.gpa);
                return .{ .hull = upload(hull) };
            },
            .sticker => {
                const sticker: core.Sticker = try .of(o.gpa, prop, style);
                return .{ .sticker = .{
                    .sticker = sticker,
                    .piece = .{ .bounds = sticker.mesh.bounds(), .near = props.upload(sticker.mesh) },
                } };
            },
        }
    }

    /// Draws the outline, if any; call last, after the sky (the
    /// sticker's border leaves no depth to keep it off), inside `beginMode3D`.
    /// @param view {game.player.View} the camera's.
    /// @param frustum {core.Frustum} the same, for the prop's second draw.
    /// @param m {props.Material} the props'.
    /// @param near {f32} the near plane's distance, m.
    /// @param inked {bool} drawn into `Ink`'s target: marked so it takes no ink.
    /// @returns {usize} how many meshes were drawn.
    pub fn draw(o: Outline, view: game.player.View, frustum: core.Frustum, m: props.Material, near: f32, inked: bool) usize {
        // Blending is off while inked, so alpha 0 is only a mark: no ink (`Ink.zig`).
        const color = if (inked) o.color & 0xFFFFFF00 else o.color;
        switch ((o.made orelse return 0).shape) {
            .hull => |mesh| {
                const v = glsl.color(color);
                rl.setShaderValue(o.material.shader, o.line_color, &v, .vec4);
                rl.gl.rlSetCullFace(@backingInt(rl.gl.rlCullMode.rl_cull_face_front));
                defer rl.gl.rlSetCullFace(@backingInt(rl.gl.rlCullMode.rl_cull_face_back));
                rl.drawMesh(mesh, o.material, rl.Matrix.identity());
                return 1;
            },
            .sticker => |s| {
                drawBorder(s.sticker, .along(view.eye, view.dir, near * near_margin), color);
                // The same vertices through the same shader land at the same
                // depth, so the prop covers all of the border inside its
                // silhouette, and nothing that stands in front of it.
                // No dig arrows: with a prop in focus no cell can be dug.
                return 1 + props.draw(&.{s.piece}, frustum, view.eye, m, null);
            },
        }
    }
};

/// Fills the sticker's borders, hidden by what stands in front but leaving
/// no depth, so the prop can be drawn over them.
fn drawBorder(sticker: core.Sticker, v: core.Sticker.View, color: u32) void {
    // rlgl batches: flush what came before with its depth writes on, and
    // these with them off.
    rl.gl.rlDrawRenderBatchActive();
    rl.gl.rlDisableDepthMask();
    defer {
        rl.gl.rlDrawRenderBatchActive();
        rl.gl.rlEnableDepthMask();
    }
    const c = rl.getColor(color);
    rl.gl.rlBegin(rl.gl.rl_triangles);
    defer rl.gl.rlEnd();
    rl.gl.rlColor4ub(c.r, c.g, c.b, c.a);
    var buf: [core.Sticker.max_corners]core.Vec3 = undefined;
    for ([_]u1{ 0, 1 }) |i| {
        const p = sticker.border(i, v, width, &buf);
        if (p.len < 3) continue;
        for (1..p.len - 1) |k| {
            for ([_]core.Vec3{ p[0], p[k], p[k + 1] }) |q| rl.gl.rlVertex3f(q.x, q.y, q.z);
        }
    }
}

fn upload(h: core.Hull) rl.Mesh {
    return mesh_upload.upload(.{
        .vertices = @ptrCast(h.positions), // Vec3 is 3 packed f32s
        .normals = @ptrCast(h.normals),
    });
}
