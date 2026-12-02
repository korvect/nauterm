use std::ffi::c_char;
use std::ptr::null_mut;

use super::common::{guard, string_from_ptr, string_to_c_ptr};

/// Returns the installed faces for the given font family as a JSON array.
///
/// # Safety
///
/// `family` must point to a valid NUL-terminated string or be null. Release
/// the returned string with `nauterm_string_free`.
#[no_mangle]
pub unsafe extern "C" fn nauterm_font_faces(family: *const c_char) -> *mut c_char {
    guard(null_mut(), || {
        let Some(family) = string_from_ptr(family) else {
            return null_mut();
        };
        serde_json::to_string(&crate::font_faces::list(&family))
            .map(string_to_c_ptr)
            .unwrap_or_else(|_| null_mut())
    })
}
