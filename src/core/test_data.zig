//! Test fixture: chunk 0,0 of the world in `world.zig`, as apicult-ffi
//! writes it, embedded via an anonymous import that build.zig adds to
//! `core`. Tests only. apicult-ffi's `fixture_is_current` test fails when it
//! goes stale; `UPDATE_FIXTURE=1 cargo test` (in `apicult-ffi/`) remakes it.
//! Also the stand-ins for `Edits` that placement tests build chunks with.
const Hex = @import("Hex.zig");

pub const chunk_bytes = @embedFile("chunk_0_0");
pub const chunk_coord: Hex = .zero;
/// apicult's cases for its seam draw rule (`ENTANGLED_SEAM_DRAWN_TABLE`),
/// copied by apicult-ffi's `drawn_table_is_current`.
pub const seam_drawn_table = @embedFile("entangled_seam_drawn");

/// No cell edited.
pub const NoEdits = struct {
    pub fn edited(_: NoEdits, _: Hex) bool {
        return false;
    }
    pub fn original(_: NoEdits, _: Hex) ?f32 {
        return null;
    }
};

/// One cell edited, its height as generated unknown.
pub const OneCell = struct {
    cell: Hex,
    pub fn edited(c: OneCell, h: Hex) bool {
        return h.eql(c.cell);
    }
    pub fn original(_: OneCell, _: Hex) ?f32 {
        return null;
    }
};

/// One dug cell; `height` is its height before the dig.
pub const OneDig = struct {
    cell: Hex,
    height: f32,
    pub fn edited(d: OneDig, h: Hex) bool {
        return h.eql(d.cell);
    }
    pub fn original(d: OneDig, h: Hex) ?f32 {
        return if (h.eql(d.cell)) d.height else null;
    }
};

/// The cells in `list` edited.
pub const EditedCells = struct {
    list: []const Hex,
    pub fn edited(e: EditedCells, h: Hex) bool {
        return Hex.indexOf(e.list, h) != null;
    }
};
