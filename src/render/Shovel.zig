//! The crosshair: a pixel-art shovel (`shovel.png`, made from
//! `artwork/showel.svg` by `artwork/shovel-pointer.sh`), blade down-left with
//! its tip where the dig aims: the screen centre, or the mouse
//! (`core.Aim`).
const std = @import("std");
const rl = @import("raylib");
const core = @import("core");
const Shovel = @This();

// Whole-pixel scale so the pixels stay square: one step per
// screen_px_per_scale of window height, at least min_scale.
const min_scale = 2;
const screen_px_per_scale = 360;
/// Alpha of the shovel while no cell is in reach under it (placeholder for
/// a sprite of its own).
const idle_alpha = 0.4;
// While a cell in reach can't be dug the shovel wiggles: it rocks round the
// blade tip, wiggle_deg either way, wiggle_hz times a second.
const wiggle_deg = 12;
const wiggle_hz = 2.5;
// ...inside an outline outline_px sprite pixels thick, cast in
// outline_steps directions round it.
const outline_px = 2;
const outline_steps = 16;
// While it can be dug the shovel is ready_scale times bigger (not a whole
// step, so its pixels may be uneven), turned ready_tilt_deg towards upright
// (negative: anticlockwise), lifted lift_px sprite pixels and bobbing bob_px
// more, bob_hz times a second; a flat hex ring ring_px sprite pixels across
// (corner to corner), ring_oval as tall as wide, ring_thick thick, marks
// the aim.
const ready_scale = 1.25;
const ready_tilt_deg = -15;
const lift_px = 4;
const bob_px = 6;
const bob_hz = 1.5;
const ring_px = 12;
const ring_oval = 0.6;
const ring_thick = 1;

texture: rl.Texture2D,
/// The sprite's shape in white, tinted for the cannot-dig outline.
silhouette: rl.Texture2D,
/// Blade tip in sprite pixels: the outer (bottom-left) corner of the opaque
/// pixel furthest down-left.
hotspot: rl.Vector2,
/// The state last drawn: ready (`can_dig`), cannot dig, or idle (`no_cell`).
state: std.meta.Tag(core.dig.Verdict) = .no_cell,
/// `rl.getTime()` when `state` began, so its animation starts at rest.
since: f64 = 0,

/// Loads the sprite (embedded, so no file access on either platform). Needs
/// the window.
/// @returns {Shovel} the crosshair; `unload` it before closing the window.
pub fn load() !Shovel {
    const image = try rl.loadImageFromMemory(".png", @embedFile("shovel.png"));
    defer rl.unloadImage(image);
    const colors = try rl.loadImageColors(image);
    defer rl.unloadImageColors(colors);
    const tip = core.sprite.downLeftTip(std.mem.sliceAsBytes(colors), @intCast(image.width)) orelse return error.EmptySprite;
    const texture = try rl.loadTextureFromImage(image);
    errdefer rl.unloadTexture(texture);
    var white = rl.imageCopy(image);
    defer rl.unloadImage(white);
    rl.imageColorBrightness(&white, 255); // every channel saturates; alpha stays
    const silhouette = try rl.loadTextureFromImage(white);
    return .{ .texture = texture, .silhouette = silhouette, .hotspot = .init(@floatFromInt(tip[0]), @floatFromInt(tip[1] + 1)) };
}

/// Frees the texture.
/// @param s {Shovel} a loaded crosshair.
pub fn unload(s: Shovel) void {
    rl.unloadTexture(s.texture);
    rl.unloadTexture(s.silhouette);
}

/// Draws the shovel with its blade tip at `at`: when the cell there can be
/// dug, bigger, more upright and bobbing above a flat hex ring at `at`;
/// when it can't, wiggling round the tip in a red outline; with no cell in reach, still and faded. Call last, over
/// the HUD.
/// @param s {*Shovel} the crosshair; keeps when its state began.
/// @param at {rl.Vector2} where the dig aims on screen, px.
/// @param verdict {core.dig.Verdict} what a dig of the cell under the tip
///   would do; `no_cell` when none is in reach.
pub fn draw(s: *Shovel, at: rl.Vector2, verdict: core.dig.Verdict) void {
    const now = rl.getTime();
    if (std.meta.activeTag(verdict) != s.state) {
        s.state = verdict;
        s.since = now;
    }
    const t: f32 = @floatCast(now - s.since);
    const base: f32 = @floatFromInt(@max(min_scale, @divTrunc(rl.getScreenHeight(), screen_px_per_scale)));
    const scale = if (s.state == .can_dig) base * ready_scale else base;
    var tip = at;
    var angle: f32 = 0;
    var tint: rl.Color = .white;
    switch (s.state) {
        // Whole sprite pixels, so the bob keeps the pixels on the grid.
        .can_dig => {
            tip.y -= (lift_px + @round(bob_px * (1 - @cos(std.math.tau * bob_hz * t)) / 2)) * scale;
            angle = ready_tilt_deg;
        },
        .floor, .shroom => angle = wiggle_deg * @sin(std.math.tau * wiggle_hz * t),
        .no_cell => tint = rl.fade(.white, idle_alpha),
    }
    const w: f32 = @floatFromInt(s.texture.width);
    const h: f32 = @floatFromInt(s.texture.height);
    const src: rl.Rectangle = .{ .x = 0, .y = 0, .width = w, .height = h };
    const dst: rl.Rectangle = .{ .x = tip.x, .y = tip.y, .width = w * scale, .height = h * scale };
    if (s.state == .floor or s.state == .shroom) for (0..outline_steps) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / outline_steps;
        const off = outline_px * scale;
        const o: rl.Rectangle = .{ .x = dst.x + off * @cos(a), .y = dst.y + off * @sin(a), .width = dst.width, .height = dst.height };
        rl.drawTexturePro(s.silhouette, src, o, s.hotspot.scale(scale), angle, rl.getColor(core.palette.shovel_blocked));
    };
    rl.drawTexturePro(s.texture, src, dst, s.hotspot.scale(scale), angle, tint);
    if (s.state == .can_dig) {
        const color = rl.getColor(core.palette.crosshair);
        const r = ring_px * base / 2;
        for (0..6) |i| {
            const a0 = std.math.tau * @as(f32, @floatFromInt(i)) / 6;
            const a1 = std.math.tau * @as(f32, @floatFromInt(i + 1)) / 6;
            rl.drawLineEx(
                .init(at.x + r * @cos(a0), at.y + r * ring_oval * @sin(a0)),
                .init(at.x + r * @cos(a1), at.y + r * ring_oval * @sin(a1)),
                ring_thick * base,
                color,
            );
        }
    }
}
