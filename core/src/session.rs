use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use zeroize::Zeroize;

use crate::error::{FiuuuError, Result};
use crate::ftp::{FtpHandle, FtpSession};
use crate::keys::HardwareSigner;
use crate::path;
use crate::sftp::SftpConnection;

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum TransferProtocol {
    Sftp,
    FtpsExplicit,
    FtpsImplicit,
    Ftp,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct ServerAddress {
    pub protocol: TransferProtocol,
    pub host: String,
    pub port: u16,
    pub username: String,
    /// Fingerprint the user approved earlier. A different one stops the connection.
    pub trusted_fingerprint: Option<String>,
}

#[derive(uniffi::Enum)]
pub enum Credential {
    Password { password: String },
    PrivateKey { text: String, passphrase: Option<String> },
    HardwareKey { point: Vec<u8>, signer: Arc<dyn HardwareSigner> },
}

/// Wipes the credential from memory when the connection attempt ends.
struct Wiped(Credential);

impl Drop for Wiped {
    fn drop(&mut self) {
        match &mut self.0 {
            Credential::Password { password } => password.zeroize(),
            Credential::PrivateKey { text, passphrase } => {
                text.zeroize();
                passphrase.zeroize();
            }
            Credential::HardwareKey { .. } => {}
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct RemoteEntry {
    pub name: String,
    pub path: String,
    /// True for folders and for links that lead to a folder.
    pub is_directory: bool,
    pub is_symlink: bool,
    pub size: Option<u64>,
    /// Seconds since 1970, UTC.
    pub modified_at: Option<i64>,
    /// The lower nine bits of the POSIX mode.
    pub permissions: Option<u32>,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct UploadOptions {
    /// Stable id of the transfer. Names the partial file, so a later attempt can continue it.
    pub transfer_id: String,
    pub replace_existing: bool,
    /// Write under the final name at once. Some press agency servers forbid renaming.
    pub write_directly: bool,
    /// Modification time to give the uploaded file, when the server allows it.
    pub modified_at: Option<i64>,
}

#[uniffi::export(with_foreign)]
pub trait TransferObserver: Send + Sync {
    fn progress(&self, transferred: u64, total: Option<u64>);
}

/// Reports progress at most ten times a second.
pub struct Progress {
    observer: Arc<dyn TransferObserver>,
    total: Option<u64>,
    last: Instant,
}

impl Progress {
    pub fn start(observer: Arc<dyn TransferObserver>, done: u64, total: Option<u64>) -> Self {
        observer.progress(done, total);
        Self { observer, total, last: Instant::now() }
    }

    pub fn update(&mut self, done: u64) {
        if self.last.elapsed() >= Duration::from_millis(100) {
            self.last = Instant::now();
            self.observer.progress(done, self.total);
        }
    }

    pub fn finish(self, done: u64) {
        self.observer.progress(done, self.total);
    }
}

pub const MAX_ENTRIES: usize = 200_000;
/// The longest folder listing that is read, in bytes.
pub const MAX_LISTING: u64 = 64 * 1024 * 1024;
pub const MAX_DEPTH: usize = 64;

pub fn partial_path(target: &str, transfer_id: &str) -> Result<String> {
    if transfer_id.is_empty() || transfer_id.len() > 64 || !transfer_id.bytes().all(|b| b.is_ascii_alphanumeric()) {
        return Err(FiuuuError::InvalidPath);
    }
    path::join_remote_path(&path::remote_parent(target), &format!(".fiuuu-{transfer_id}.part"))
}

pub fn sort(entries: &mut [RemoteEntry]) {
    entries.sort_by_cached_key(|entry| (!entry.is_directory, entry.name.to_lowercase()));
}

enum Backend {
    Sftp(SftpConnection),
    // FTP allows one command at a time; `handle` can stop it from another thread.
    Ftp { session: Mutex<FtpSession>, handle: FtpHandle },
}

/// One signed-in connection. Calls block; `disconnect` may be called from any thread.
#[derive(uniffi::Object)]
pub struct RemoteSession {
    backend: Backend,
}

macro_rules! dispatch {
    ($self:ident, $method:ident($($argument:expr),*)) => {
        match &$self.backend {
            Backend::Sftp(connection) => connection.$method($($argument),*),
            Backend::Ftp { session, handle } => {
                let mut session = session.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
                handle.explain(session.$method($($argument),*))
            }
        }
    };
}

#[uniffi::export]
impl RemoteSession {
    /// Connects, checks the server's identity and only then sends the credential.
    #[uniffi::constructor]
    pub fn connect(address: ServerAddress, credential: Credential) -> Result<Arc<Self>> {
        let credential = Wiped(credential);
        let host = address.host.trim().trim_start_matches('[').trim_end_matches(']').to_owned();
        let valid_host = !host.is_empty() && !host.chars().any(|c| c.is_whitespace() || c.is_control() || c == '/');
        let valid_user = !address.username.is_empty() && !address.username.chars().any(char::is_control);
        if !valid_host || !valid_user || address.port == 0 {
            return Err(FiuuuError::InvalidAddress);
        }
        let address = ServerAddress { host, ..address };
        let backend = if address.protocol == TransferProtocol::Sftp {
            Backend::Sftp(SftpConnection::connect(&address, &credential.0)?)
        } else {
            let (session, handle) = FtpSession::connect(&address, &credential.0)?;
            Backend::Ftp { session: Mutex::new(session), handle }
        };
        Ok(Arc::new(Self { backend }))
    }

    /// The folder the server opens after signing in.
    pub fn home(&self) -> String {
        match &self.backend {
            Backend::Sftp(connection) => connection.home().to_owned(),
            Backend::Ftp { handle, .. } => handle.home().to_owned(),
        }
    }

    pub fn list(&self, folder: &str) -> Result<Vec<RemoteEntry>> {
        path::check(folder)?;
        let mut entries = dispatch!(self, list(folder))?;
        sort(&mut entries);
        Ok(entries)
    }

    /// Size and modification time of one file, or `NotFound`.
    pub fn stat(&self, path: &str) -> Result<RemoteEntry> {
        path::check(path)?;
        dispatch!(self, stat(path))
    }

    pub fn create_folder(&self, path: &str) -> Result<()> {
        path::check(path)?;
        dispatch!(self, create_folder(path))
    }

    /// Renames or moves an item. Never replaces another one.
    pub fn rename(&self, from: &str, to: &str) -> Result<()> {
        path::check(from)?;
        path::check(to)?;
        dispatch!(self, rename(from, to))
    }

    /// Deletes a file, a link (never its target) or a folder with everything in it.
    pub fn delete(&self, entry: RemoteEntry) -> Result<()> {
        path::check(&entry.path)?;
        if entry.path.trim_end_matches('/').is_empty() {
            return Err(FiuuuError::InvalidPath);
        }
        dispatch!(self, delete(&entry))
    }

    pub fn set_permissions(&self, path: &str, mode: u32) -> Result<()> {
        path::check(path)?;
        if mode > 0o777 {
            return Err(FiuuuError::InvalidPath);
        }
        dispatch!(self, set_permissions(path, mode))
    }

    /// Sends a local file and checks its size on the server. Returns the bytes sent now.
    pub fn upload(
        &self,
        local_path: &str,
        remote_path: &str,
        options: UploadOptions,
        observer: Arc<dyn TransferObserver>,
    ) -> Result<u64> {
        path::check(remote_path)?;
        partial_path(remote_path, &options.transfer_id)?;
        dispatch!(self, upload(local_path, remote_path, &options, observer))
    }

    /// Receives into `local_path`. With `resume`, keeps the bytes already in that file.
    pub fn download(
        &self,
        remote_path: &str,
        local_path: &str,
        resume: bool,
        observer: Arc<dyn TransferObserver>,
    ) -> Result<u64> {
        path::check(remote_path)?;
        dispatch!(self, download(remote_path, local_path, resume, observer))
    }

    /// Removes what an abandoned upload left on the server.
    pub fn discard_partial(&self, remote_path: &str, transfer_id: &str) -> Result<()> {
        let partial = partial_path(remote_path, transfer_id)?;
        dispatch!(self, remove_file(&partial))
    }

    /// Ends the connection at once. A running call returns `Cancelled`.
    pub fn disconnect(&self) {
        match &self.backend {
            Backend::Sftp(connection) => connection.disconnect(),
            Backend::Ftp { handle, .. } => handle.disconnect(),
        }
    }
}

impl Drop for RemoteSession {
    fn drop(&mut self) {
        self.disconnect();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_partial_files_only_from_plain_ids() {
        assert_eq!(partial_path("/a/b.jpg", "0Af").unwrap(), "/a/.fiuuu-0Af.part");
        for id in ["", "../x", "a b", "a\r\n"] {
            assert!(partial_path("/a", id).is_err());
        }
    }
}
