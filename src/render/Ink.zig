//! Ink lines round silhouettes (`core.ink`): the 3D scene is drawn into a
//! target whose depth the shader can sample, then to the screen through the
//! ink shader, which darkens the pixels on both sides of a silhouette
//! (`core.ink.inks`) unless the nearer surface is foliage (alpha 0,
//! `props.zig`), fading out with the fog. Without a sampleable depth texture (WebGL 1 without
//! WEBGL_depth_texture) there is no target, and the frame is drawn to the
//! screen without ink.
const std = @import("std");
const rl = @import("raylib");
const core = @import("core");
const glsl = @import("glsl.zig");
const Ink = @This();

/// The alpha the focus outline writes into the target (`outline.zig`), which
/// the ink shader leaves clean: between foliage's 0 and the rest's 1.
pub const outline_alpha: u8 = 0x80;
/// raylib's own format number for a depth texture (`LoadRenderTexture`); only the id is read.
const depth_format = 19;

/// GL's `GL_EXTENSIONS`, for `glGetString`.
const gl_extensions = 0x1F03;
/// The extensions by which rlgl gives GL 2.1 and GLES 2 depth textures.
const depth_extensions = [_][]const u8{ "GL_ARB_depth_texture", "GL_OES_depth_texture", "GL_WEBGL_depth_texture" };

// GL itself, which rlgl doesn't wrap; native GL and emscripten's WebGL both have it.
extern fn glGetString(name: c_uint) callconv(.c) ?[*:0]const u8;

const vs =
    \\IN vec3 vertexPosition;
    \\IN vec2 vertexTexCoord;
    \\uniform mat4 mvp;
    \\OUT vec2 uv;
    \\void main() {
    \\    uv = vertexTexCoord;
    \\    gl_Position = mvp * vec4(vertexPosition, 1.0);
    \\}
;
const fs =
    \\#ifdef GL_FRAGMENT_PRECISION_HIGH
    \\precision highp float;
    \\// GLSL ES samplers default to lowp, which would crush the depth.
    \\precision highp sampler2D;
    \\#endif
    \\IN vec2 uv;
    \\uniform sampler2D texture0;
    \\uniform sampler2D depthTex;
    \\uniform vec2 texel;
    \\uniform vec2 clip;
    \\uniform float edgeMin;
    \\uniform float nearPx;
    \\uniform float farPx;
    \\uniform float thinTo;
    \\uniform float inkShade;
    \\uniform float fogStart;
    \\uniform float fogEnd;
    \\// Linear view depth from the depth buffer, between clip.x and clip.y.
    \\float depthAt(vec2 p) {
    \\    float d = TEX(depthTex, p).r * 2.0 - 1.0;
    \\    return 2.0 * clip.x * clip.y / (clip.y + clip.x - d * (clip.y - clip.x));
    \\}
    \\// Alpha 1 takes ink; 0 is foliage (props.zig) and outline_alpha the
    \\// focus outline (outline.zig), which don't.
    \\float inkable(float a) {
    \\    return step(0.75, a);
    \\}
    \\// core.ink.edge
    \\float edge(float a, float c, float b) {
    \\    return 2.0 - c / a - c / b;
    \\}
    \\void main() {
    \\    vec4 here = TEX(texture0, uv);
    \\    float c = depthAt(uv);
    \\    float px = mix(nearPx, farPx, smoothstep(0.0, thinTo, c));
    \\    vec2 dx = vec2(texel.x * px, 0.0);
    \\    vec2 dy = vec2(0.0, texel.y * px);
    \\    float l = depthAt(uv - dx);
    \\    float r = depthAt(uv + dx);
    \\    float d = depthAt(uv - dy);
    \\    float u = depthAt(uv + dy);
    \\    float ex = edge(l, c, r);
    \\    float ey = edge(d, c, u);
    \\    // core.ink.inks, on both sides of a silhouette; none where the nearer
    \\    // surface isn't inkable: the pixel itself on the near side, its
    \\    // nearer neighbour on the far side. Never on the focus outline.
    \\    float nearSide = step(edgeMin, max(ex, ey)) * inkable(here.a);
    \\    float farX = step(edgeMin, -ex) * inkable(TEX(texture0, l < r ? uv - dx : uv + dx).a);
    \\    float farY = step(edgeMin, -ey) * inkable(TEX(texture0, d < u ? uv - dy : uv + dy).a);
    \\    float outline = step(0.25, here.a) * (1.0 - step(0.75, here.a));
    \\    // Faded by the nearer surface's distance, not the sky's behind it.
    \\    float z = min(c, min(min(l, r), min(d, u)));
    \\    float ink = max(nearSide, max(farX, farY)) * (1.0 - outline) * (1.0 - smoothstep(fogStart, fogEnd, z));
    \\    FRAG_COLOR = vec4(mix(here.rgb, here.rgb * inkShade, ink), 1.0);
    \\}
;

shader: rl.Shader,
texel: c_int,
clip: c_int,
depth: c_int,
/// The scene's target at `size`; null before the first `begin`, or if it
/// can't be made at that size.
target: ?rl.RenderTexture2D = null,
/// The screen size the target was last made (or failed to be made) at.
size: [2]i32 = .{ 0, 0 },

/// Compiles the ink shader. Call after the window opens; free with `unload`.
/// @returns {Ink} no target yet; see `glsl.load` for its errors.
pub fn load() !Ink {
    const shader = try glsl.load(vs, fs);
    glsl.setFog(shader);
    glsl.setFloat(shader, "edgeMin", core.ink.edge_min);
    glsl.setFloat(shader, "nearPx", core.ink.near_px);
    glsl.setFloat(shader, "farPx", core.ink.far_px);
    glsl.setFloat(shader, "thinTo", core.ink.thin_to);
    glsl.setFloat(shader, "inkShade", core.ink.shade);
    return .{
        .shader = shader,
        .texel = rl.getShaderLocation(shader, "texel"),
        .clip = rl.getShaderLocation(shader, "clip"),
        .depth = rl.getShaderLocation(shader, "depthTex"),
    };
}

/// Frees the target and the shader.
pub fn unload(ink: *Ink) void {
    ink.free();
    rl.unloadShader(ink.shader);
}

fn free(ink: *Ink) void {
    if (ink.target) |t| rl.unloadRenderTexture(t);
    ink.target = null;
}

/// Starts drawing into the target, cleared, made anew whenever the screen's
/// size changes. Pair with `end`.
/// @returns {bool} false, and nothing started, if the target can't be made:
///   draw to the screen then.
pub fn begin(ink: *Ink) bool {
    const size: [2]i32 = .{ rl.getScreenWidth(), rl.getScreenHeight() };
    if (!std.mem.eql(i32, &size, &ink.size)) {
        ink.free();
        ink.size = size;
        ink.target = make(size[0], size[1]) catch |err| blk: {
            std.log.err("no ink lines at {d}x{d}: {t}", .{ size[0], size[1], err });
            break :blk null;
        };
    }
    const t = ink.target orelse return false;
    rl.beginTextureMode(t);
    rl.clearBackground(rl.getColor(core.palette.background)); // the sky covers it
    return true;
}

/// Ends the target and draws it to the screen through the ink shader.
/// @param near {f32} the near clip plane the scene was drawn with.
/// @param far {f32} its far clip plane.
pub fn end(ink: *Ink, near: f32, far: f32) void {
    rl.endTextureMode();
    const t = ink.target.?;
    const w: f32 = @floatFromInt(t.texture.width);
    const h: f32 = @floatFromInt(t.texture.height);
    rl.beginShaderMode(ink.shader);
    defer rl.endShaderMode();
    const texel: [2]f32 = .{ 1 / w, 1 / h };
    rl.setShaderValue(ink.shader, ink.texel, &texel, .vec2);
    const clip: [2]f32 = .{ near, far };
    rl.setShaderValue(ink.shader, ink.clip, &clip, .vec2);
    rl.setShaderValueTexture(ink.shader, ink.depth, t.depth);
    // Render textures are upside down.
    rl.drawTextureRec(t.texture, .{ .x = 0, .y = 0, .width = w, .height = -h }, .{ .x = 0, .y = 0 }, .white);
}

/// A framebuffer of a colour and a depth texture, `w` × `h`.
fn make(w: i32, h: i32) error{ NoFramebuffer, NoDepthTexture }!rl.RenderTexture2D {
    const gl = rl.gl;
    const id = gl.rlLoadFramebuffer();
    if (id == 0) return error.NoFramebuffer;
    errdefer gl.rlUnloadFramebuffer(id);
    // Without depth textures rlgl hands back a renderbuffer, which can't be
    // sampled; attached as a texture it may leave the framebuffer complete
    // with no depth at all (WebGL), or attach another texture of that id.
    if (!depthTextures()) return error.NoDepthTexture;
    const depth = gl.rlLoadTextureDepth(w, h, false);
    const color = gl.rlLoadTexture(null, w, h, @backingInt(gl.rlPixelFormat.rl_pixelformat_uncompressed_r8g8b8a8), 1);
    const texture2d: i32 = @intCast(@backingInt(gl.rlFramebufferAttachTextureType.rl_attachment_texture2d));
    gl.rlFramebufferAttach(id, color, @intCast(@backingInt(gl.rlFramebufferAttachType.rl_attachment_color_channel0)), texture2d, 0);
    gl.rlFramebufferAttach(id, depth, @intCast(@backingInt(gl.rlFramebufferAttachType.rl_attachment_depth)), texture2d, 0);
    const t: rl.RenderTexture2D = .{
        .id = id,
        .texture = .{ .id = color, .width = w, .height = h, .mipmaps = 1, .format = .uncompressed_r8g8b8a8 },
        .depth = .{ .id = depth, .width = w, .height = h, .mipmaps = 1, .format = @fromBackingInt(@intCast(depth_format)) },
    };
    if (!gl.rlFramebufferComplete(id)) {
        gl.rlUnloadTexture(color); // the depth texture goes with the framebuffer
        return error.NoDepthTexture;
    }
    return t;
}

/// Whether `rlLoadTextureDepth` makes a texture, by rlgl's own rule: always
/// on GL 3.3+ and GLES 3, by extension on GL 2.1 and GLES 2.
fn depthTextures() bool {
    return switch (@as(rl.gl.rlGlVersion, @fromBackingInt(@intCast(rl.gl.rlGetVersion())))) {
        .rl_opengl_33, .rl_opengl_43, .rl_opengl_es_30 => true,
        .rl_opengl_11, .rl_opengl_software => false,
        .rl_opengl_21, .rl_opengl_es_20 => {
            const list = std.mem.span(glGetString(gl_extensions) orelse return false);
            for (depth_extensions) |e| if (std.mem.indexOf(u8, list, e) != null) return true;
            return false;
        },
    };
}
