//! The game's Rust generators behind a C ABI, linked into zig-fatmile as one
//! static library: two would each bring their own copy of Rust's std. Each
//! generator has its own file and knows nothing of the other:
//!
//! - `apicult`: the terrain, chunk by chunk (apicult-desigual);
//! - `flora`: the trees (flora-core).
//!
//! Here is only what they share: how bytes cross to Zig and come back.

pub mod apicult;
pub mod flora;

/// Hands `bytes` to the C side, which gives them back with `gen_free`.
///
/// @returns {*mut u8} the bytes, or null if there are none.
///
/// # Safety
/// `out_len` must be valid for a write.
unsafe fn hand_over(bytes: Vec<u8>, out_len: *mut usize) -> *mut u8 {
    unsafe { *out_len = bytes.len() };
    match bytes.is_empty() {
        true => std::ptr::null_mut(),
        false => Box::into_raw(bytes.into_boxed_slice()).cast(),
    }
}

/// Frees bytes from `ac_chunk`, `ac_cells_round` or `fl_trees`.
///
/// @param ptr {*mut u8} — what the call returned.
/// @param len {usize} — the byte count it wrote to `out_len`.
///
/// # Safety
/// `ptr` and `len` must come from one such call, freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gen_free(ptr: *mut u8, len: usize) {
    drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, len)) });
}

#[cfg(test)]
mod tests {
    /// Fails unless `src/core/testdata/<name>` holds `bytes`;
    /// `UPDATE_FIXTURE=1` rewrites it first.
    pub(crate) fn fixture_holds(name: &str, bytes: &[u8]) {
        let path = format!("{}/../src/core/testdata/{name}", env!("CARGO_MANIFEST_DIR"));
        if std::env::var_os("UPDATE_FIXTURE").is_some() {
            std::fs::write(&path, bytes).unwrap();
        }
        assert!(
            std::fs::read(&path).is_ok_and(|old| old == bytes),
            "{name} is stale: UPDATE_FIXTURE=1 cargo test"
        );
    }
}
