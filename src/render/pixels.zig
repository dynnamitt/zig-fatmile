//! How big one drawn pixel of the overlay (the HUD's text, the
//! shovel) is on screen, so it keeps its size relative to the window; and
//! the window's size.
const rl = @import("raylib");

// One step per screen_px_per_scale of window height, at least min_scale.
const min_scale = 2;
const screen_px_per_scale = 360;

/// Screen pixels per overlay pixel: whole, so the pixels stay square.
/// @returns {i32} the scale for the window's current height.
pub fn scale() i32 {
    return @max(min_scale, @divTrunc(rl.getScreenHeight(), screen_px_per_scale));
}

/// The window's current size, px, as `core` takes it.
pub fn screen() [2]f32 {
    return .{ @floatFromInt(rl.getScreenWidth()), @floatFromInt(rl.getScreenHeight()) };
}
