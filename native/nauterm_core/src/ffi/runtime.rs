use std::ffi::c_char;
use std::fs::{self, File, OpenOptions, TryLockError};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use super::common::{guard, string_from_ptr};

// Keep the lock across Dart isolate restarts and release it on process exit.
static DATA_DIRECTORY_LOCK: Mutex<Option<(PathBuf, File)>> = Mutex::new(None);

#[no_mangle]
pub extern "C" fn nauterm_runtime_lock_data_directory(directory: *const c_char) -> bool {
    guard(false, || {
        let Some(directory) = string_from_ptr(directory) else {
            return false;
        };
        match lock_data_directory(Path::new(&directory)) {
            Ok(()) => true,
            Err(error) => {
                eprintln!("Nauterm could not lock its data directory: {error}");
                false
            }
        }
    })
}

fn lock_data_directory(directory: &Path) -> Result<(), String> {
    let mut locked = DATA_DIRECTORY_LOCK
        .lock()
        .map_err(|_| "The data directory lock is unavailable")?;
    fs::create_dir_all(directory).map_err(|error| error.to_string())?;
    let directory = directory
        .canonicalize()
        .map_err(|error| error.to_string())?;
    if let Some((current, _)) = locked.as_ref() {
        return if *current == directory {
            Ok(())
        } else {
            Err("This process already locked a different data directory".into())
        };
    }

    let mut options = OpenOptions::new();
    options.read(true).write(true).create(true).truncate(false);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600).custom_flags(libc::O_NOFOLLOW);
    }
    let file = options
        .open(directory.join("workspace-state.lock"))
        .map_err(|error| error.to_string())?;
    file.try_lock().map_err(|error| match error {
        TryLockError::WouldBlock => "Another process is using this data directory".into(),
        TryLockError::Error(error) => error.to_string(),
    })?;
    *locked = Some((directory, file));
    Ok(())
}

#[no_mangle]
pub extern "C" fn nauterm_runtime_initialize() {
    crate::runtime::initialize();
}

#[no_mangle]
pub extern "C" fn nauterm_runtime_prepare_shutdown() {
    crate::runtime::prepare_shutdown();
}
