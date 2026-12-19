use super::*;
use crate::ai_capabilities::files::{checked_text, Action, FileTask, LIMIT};
use russh_sftp::protocol::FileAttributes;

fn unavailable<T>(_: T) -> String {
    "File unavailable, sensitive, or changed.".into()
}

async fn read(sftp: &SftpSession, path: &str) -> Result<String, String> {
    let file = sftp.open(path.to_owned()).await.map_err(unavailable)?;
    if !file.metadata().await.map_err(unavailable)?.is_regular() {
        return Err(unavailable(()));
    }
    let mut bytes = Vec::new();
    file.take(LIMIT + 1)
        .read_to_end(&mut bytes)
        .await
        .map_err(unavailable)?;
    checked_text(bytes).map_err(unavailable)
}

async fn absent(sftp: &SftpSession, path: &str) -> Result<(), String> {
    match sftp.symlink_metadata(path.to_owned()).await {
        Err(russh_sftp::client::error::Error::Status(status))
            if status.status_code == russh_sftp::protocol::StatusCode::NoSuchFile =>
        {
            Ok(())
        }
        _ => Err(unavailable(())),
    }
}

pub(in crate::ssh) async fn execute(
    sftp: &SftpSession,
    task: FileTask,
    progress: &mut SftpTaskProgress,
) -> Result<Option<String>, String> {
    task.validate().map_err(unavailable)?;
    progress.ensure_not_cancelled()?;
    let path = join_remote_path(&task.directory, &task.name);
    let permissions = if matches!(
        task.action,
        Action::Write { before: None, .. } | Action::Upload { .. }
    ) {
        absent(sftp, &path).await?;
        0o600
    } else {
        let attrs = sftp
            .symlink_metadata(path.clone())
            .await
            .map_err(unavailable)?;
        if !attrs.is_regular() {
            return Err(unavailable(()));
        }
        attrs.permissions.unwrap_or(0o600) & 0o777
    };
    match task.action {
        Action::Read => return read(sftp, &path).await.map(Some),
        Action::Write { before, after } => {
            let staging = unique_remote_staging_path(sftp, &path, "edit").await?;
            let mut attrs = FileAttributes::empty();
            attrs.permissions = Some(permissions);
            let mut out = sftp
                .open_with_flags_and_attributes(
                    staging.clone(),
                    OpenFlags::CREATE | OpenFlags::EXCLUDE | OpenFlags::WRITE,
                    attrs,
                )
                .await
                .map_err(unavailable)?;
            let result = async {
                out.write_all(after.as_bytes()).await.map_err(unavailable)?;
                out.shutdown().await.map_err(unavailable)?;
                if let Some(expected) = &before {
                    if !sftp
                        .symlink_metadata(path.clone())
                        .await
                        .map_err(unavailable)?
                        .is_regular()
                        || read(sftp, &path).await? != *expected
                    {
                        return Err(unavailable(()));
                    }
                } else {
                    absent(sftp, &path).await?;
                }
                progress.ensure_not_cancelled()?;
                commit_remote_staging_path(sftp, &staging, &path, before.is_some()).await
            }
            .await;
            if result.is_err() {
                let _ = sftp.remove_file(staging).await;
            }
            result?;
        }
        Action::Rename { new_name, folder } => {
            let dir = if let Some(folder) = folder {
                let target = join_remote_path(&task.directory, &folder);
                if !sftp
                    .symlink_metadata(target.clone())
                    .await
                    .map_err(unavailable)?
                    .is_dir()
                {
                    return Err(unavailable(()));
                }
                target
            } else {
                task.directory
            };
            let dest = join_remote_path(&dir, &new_name);
            absent(sftp, &dest).await?;
            progress.ensure_not_cancelled()?;
            sftp.rename(path, dest).await.map_err(unavailable)?;
        }
        Action::Upload { local_directory } => {
            let local = Path::new(&local_directory).join(task.name);
            if !local.is_absolute() || !local.symlink_metadata().map_err(unavailable)?.is_file() {
                return Err(unavailable(()));
            }
            upload_sftp_path(sftp, &local, &path, false, 1, None, progress).await?;
        }
        Action::Download { local_directory } => {
            let dir = Path::new(&local_directory);
            if !dir.is_absolute() || !dir.symlink_metadata().map_err(unavailable)?.is_dir() {
                return Err(unavailable(()));
            }
            let dest = dir.join(task.name);
            if dest.symlink_metadata().is_ok() {
                return Err(unavailable(()));
            }
            let file = sftp.open(path).await.map_err(unavailable)?;
            if !file.metadata().await.map_err(unavailable)?.is_regular() {
                return Err(unavailable(()));
            }
            let mut reader = file;
            let mut temp = tempfile::NamedTempFile::new_in(dir).map_err(unavailable)?;
            let mut buf = vec![0; SFTP_TRANSFER_BUFFER_SIZE];
            loop {
                progress.ensure_not_cancelled()?;
                let n = reader.read(&mut buf).await.map_err(unavailable)?;
                if n == 0 {
                    break;
                }
                temp.write_all(&buf[..n]).map_err(unavailable)?;
            }
            temp.persist_noclobber(dest).map_err(unavailable)?;
        }
    }
    Ok(None)
}
