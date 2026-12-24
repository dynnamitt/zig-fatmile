//! The overlay's two typefaces, embedded like the shovel, so there is no
//! file access on either platform. Both are CC0 (`fonts/LICENSE.txt`).
const rl = @import("raylib");
const Fonts = @This();

// Glyph sizes in the atlases, px: about the biggest each is drawn at.
// Mipmaps keep smaller text smooth.
const text_px = 64;
const title_px = 160;
/// The menu's title, and all the glyphs its atlas holds.
pub const title_text = "FATMILE";

/// Fragile Bombers: the HUD and the menu's items (ASCII).
text: rl.Font,
/// Golden Girdle: the menu's title, `title_text` only.
title: rl.Font,

/// Needs the window. `unload` it before closing that.
pub fn load() !Fonts {
    const text = try loadFont(@embedFile("fonts/fragile-bombers.otf"), text_px, null);
    errdefer rl.unloadFont(text);
    var glyphs: [title_text.len]i32 = undefined;
    for (title_text, &glyphs) |c, *g| g.* = c;
    return .{ .text = text, .title = try loadFont(@embedFile("fonts/golden-girdle.otf"), title_px, &glyphs) };
}

pub fn unload(f: Fonts) void {
    rl.unloadFont(f.text);
    rl.unloadFont(f.title);
}

fn loadFont(data: []const u8, px: i32, glyphs: ?[]const i32) !rl.Font {
    var font = try rl.loadFontFromMemory(".otf", data, px, glyphs);
    rl.genTextureMipmaps(&font.texture);
    rl.setTextureFilter(font.texture, .trilinear);
    return font;
}
