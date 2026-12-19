//! A client fills in the directory from a live file pane after approval.
//! The model may supply individual base names, never paths or endpoint options.
use serde::Deserialize;
use std::{
    fs,
    io::{self, Read, Write},
    path::Path,
};
use tempfile::NamedTempFile;

pub(crate) const LIMIT: u64 = 16 * 1024;

#[derive(Clone, Debug, Deserialize)]
pub struct FileTask {
    pub directory: String,
    pub name: String,
    #[serde(flatten)]
    pub action: Action,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(tag = "action", rename_all = "snake_case")]
pub enum Action {
    Read,
    Write {
        before: Option<String>,
        after: String,
    },
    Rename {
        new_name: String,
        folder: Option<String>,
    },
    Upload {
        local_directory: String,
    },
    Download {
        local_directory: String,
    },
}

fn allowed_name(name: &str) -> bool {
    let lower = name.to_ascii_lowercase();
    !name.trim().is_empty()
        && name.trim() == name
        && !name.ends_with('.')
        && !name.contains(['/', '\\', ':'])
        && !name.chars().any(char::is_control)
        && !matches!(
            lower.as_str(),
            ".ssh"
                | ".aws"
                | ".gnupg"
                | ".netrc"
                | ".npmrc"
                | "credentials"
                | "shadow"
                | "kubeconfig"
                | "authorized_keys"
        )
        && !lower.starts_with(".env")
        && !lower.starts_with("id_")
        && ![
            ".key", ".p12", ".pfx", ".pem", ".kdbx", ".ppk", ".db", ".sqlite", ".jks",
        ]
        .iter()
        .any(|suffix| lower.ends_with(suffix))
}
fn reject() -> io::Error {
    io::Error::other("File unavailable, sensitive, or changed.")
}
pub(crate) fn checked_text(bytes: Vec<u8>) -> io::Result<String> {
    let text = String::from_utf8(bytes).map_err(|_| reject())?;
    let upper = text.to_ascii_uppercase();
    if bytes_sensitive(&upper)
        || text.len() > LIMIT as usize
        || text
            .chars()
            .any(|c| c.is_control() && !matches!(c, '\t' | '\r' | '\n'))
    {
        return Err(reject());
    }
    Ok(text)
}
fn bytes_sensitive(upper: &str) -> bool {
    [
        "PRIVATE KEY",
        "PASSPHRASE",
        "PASSWORD",
        "ACCESS_TOKEN",
        "API_KEY",
        "CLIENT_SECRET",
        "SECRET_ACCESS_KEY",
        "BEARER ",
    ]
    .iter()
    .any(|s| upper.contains(s))
}

fn read(path: &Path) -> io::Result<String> {
    let mut options = fs::OpenOptions::new();
    options.read(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK);
    }
    let file = options.open(path)?;
    if !file.metadata()?.is_file() {
        return Err(reject());
    }
    let mut buf = Vec::new();
    file.take(LIMIT + 1).read_to_end(&mut buf)?;
    checked_text(buf)
}

impl FileTask {
    pub(crate) fn validate(&self) -> io::Result<()> {
        if !allowed_name(&self.name) || self.directory.is_empty() {
            return Err(reject());
        }
        match &self.action {
            Action::Write { after, .. } => {
                checked_text(after.as_bytes().to_vec())?;
            }
            Action::Rename { new_name, folder }
                if !allowed_name(new_name)
                    || folder.as_deref().is_some_and(|s| !allowed_name(s)) =>
            {
                return Err(reject())
            }
            _ => {}
        }
        Ok(())
    }

    pub fn local(&self) -> io::Result<Option<String>> {
        self.validate()?;
        let dir = Path::new(&self.directory);
        if !dir.is_absolute() || !dir.symlink_metadata()?.is_dir() {
            return Err(reject());
        }
        let path = dir.join(&self.name);
        if !matches!(self.action, Action::Write { before: None, .. })
            && !path.symlink_metadata()?.is_file()
        {
            return Err(reject());
        }
        match &self.action {
            Action::Read => return read(&path).map(Some),
            Action::Write { before, after } => {
                let mut temp = NamedTempFile::new_in(dir)?;
                temp.write_all(after.as_bytes())?;
                temp.as_file().sync_all()?;
                if let Some(expected) = before {
                    let original = path.symlink_metadata()?;
                    if !original.is_file() || read(&path)? != *expected {
                        return Err(reject());
                    }
                    temp.as_file().set_permissions(original.permissions())?;
                    temp.persist(path)?;
                } else {
                    temp.persist_noclobber(path)?;
                }
            }
            Action::Rename { new_name, folder } => {
                let target_dir = dir.join(folder.as_deref().unwrap_or(""));
                if !target_dir.symlink_metadata()?.is_dir() {
                    return Err(reject());
                }
                let target = target_dir.join(new_name);
                // rename() can silently replace a destination on Unix.
                fs::hard_link(&path, &target)?;
                if let Err(e) = fs::remove_file(path) {
                    let _ = fs::remove_file(target);
                    return Err(e);
                }
            }
            _ => return Err(reject()),
        }
        Ok(None)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn patch_requires_exact_content_and_create_never_overwrites() {
        let dir = tempfile::tempdir().unwrap();
        let mut task = FileTask {
            directory: dir.path().to_str().unwrap().into(),
            name: "app.conf".into(),
            action: Action::Write {
                before: None,
                after: "one".into(),
            },
        };
        task.local().unwrap();
        assert!(task.local().is_err());
        task.action = Action::Write {
            before: Some("one".into()),
            after: "two".into(),
        };
        task.local().unwrap();
        assert!(task.local().is_err());
        task.action = Action::Read;
        assert_eq!(task.local().unwrap().as_deref(), Some("two"));
        task.action = Action::Rename {
            new_name: "../bad".into(),
            folder: None,
        };
        assert!(task.local().is_err());
        task.action = Action::Rename {
            new_name: "ok".into(),
            folder: None,
        };
        task.local().unwrap();
        assert_eq!(fs::read_to_string(dir.path().join("ok")).unwrap(), "two");
    }

    #[test]
    fn rejects_paths_links_credentials_binary_and_oversized_files() {
        for name in [
            ".",
            "..",
            "a/b",
            "a\\b",
            "D:foo",
            "id_ed25519",
            ".env.local",
            "abc.key",
            "x\nx",
        ] {
            assert!(!allowed_name(name));
        }
        for bytes in [
            vec![0],
            vec![b'a'; LIMIT as usize + 1],
            b"-----BEGIN OPENSSH PRIVATE KEY-----".to_vec(),
            b"password=abc".to_vec(),
        ] {
            assert!(checked_text(bytes).is_err());
        }
        #[cfg(unix)]
        {
            let dir = tempfile::tempdir().unwrap();
            fs::write(dir.path().join("secret"), "data").unwrap();
            std::os::unix::fs::symlink("secret", dir.path().join("link")).unwrap();
            let task = FileTask {
                directory: dir.path().to_str().unwrap().into(),
                name: "link".into(),
                action: Action::Read,
            };
            assert!(task.local().is_err());
        }
    }
}
