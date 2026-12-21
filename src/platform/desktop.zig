//! Desktop windowing raylib doesn't offer: the starting window's size from
//! the monitor's usable area. Not for the web, where the canvas always
//! fills the page (`web/shell.html`).
const rl = @import("raylib");

/// How much of the usable width and height the window opens at.
const window_share: f32 = 0.8;

const Monitor = opaque {};
// GLFW, which raylib links in. raylib itself only gives a monitor's full
// size, panels and docks included.
extern fn glfwGetMonitors(count: *c_int) ?[*]*Monitor;
extern fn glfwGetMonitorWorkarea(monitor: *Monitor, x: *c_int, y: *c_int, width: *c_int, height: *c_int) void;

/// Resizes the open window to `window_share` of its monitor's usable area
/// (less panels and docks), centred there. Leaves it as it is if the area
/// isn't known.
pub fn fitWindow() void {
    var count: c_int = 0;
    const monitors = glfwGetMonitors(&count) orelse return;
    const current = rl.getCurrentMonitor();
    if (current < 0 or current >= count) return;
    var x: c_int = 0;
    var y: c_int = 0;
    var width: c_int = 0;
    var height: c_int = 0;
    glfwGetMonitorWorkarea(monitors[@intCast(current)], &x, &y, &width, &height);
    if (width <= 0 or height <= 0) return;
    const w = share(width);
    const h = share(height);
    rl.setWindowSize(w, h);
    rl.setWindowPosition(x + @divTrunc(width - w, 2), y + @divTrunc(height - h, 2));
}

fn share(length: c_int) c_int {
    return @trunc(@as(f32, @floatFromInt(length)) * window_share);
}
