use std::ffi::c_char;

use serde::Deserialize;
use zeroize::Zeroizing;

use super::common::{guard, string_from_ptr, string_to_c_ptr};
use crate::ssh::keygen::{self, KeyType, PrivateKeyCipher};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Request {
    kind: KeyType,
    bits: Option<usize>,
    name: String,
    passphrase: String,
    cipher: PrivateKeyCipher,
    rounds: u32,
}

/// Generates an SSH identity from a JSON request.
///
/// # Safety
/// `request_json` must be null or point to a valid NUL-terminated C string for
/// the duration of this call. Release the result with `nauterm_string_free`.
#[no_mangle]
pub unsafe extern "C" fn nauterm_ssh_generate_key(request_json: *const c_char) -> *mut c_char {
    guard(std::ptr::null_mut(), || {
        let result = (|| {
            let request = string_from_ptr(request_json)
                .map(Zeroizing::new)
                .ok_or("Missing SSH key generation request.")?;
            let request: Request = serde_json::from_str(&request).map_err(|err| err.to_string())?;
            let passphrase = Zeroizing::new(request.passphrase);
            keygen::generate(
                request.kind,
                request.bits,
                &request.name,
                &passphrase,
                request.cipher,
                request.rounds,
            )
        })();
        let response = match result {
            Ok(key) => serde_json::json!({ "ok": true, "value": key }),
            Err(error) => serde_json::json!({ "ok": false, "error": error }),
        };
        string_to_c_ptr(response.to_string())
    })
}
