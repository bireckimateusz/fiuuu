use std::borrow::Cow;
use std::future::Future;
use std::io::{self, ErrorKind, Read, Write};
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::task::{Context, Poll};
use std::time::Duration;

use russh::client::{self, AuthResult, KeyboardInteractiveAuthResponse};
use russh::keys::{Algorithm, HashAlg, PrivateKeyWithHashAlg, PublicKeyOrCertificate};
use russh::MethodKind;
use russh_sftp::client::error::Error as SftpError;
use russh_sftp::client::SftpSession;
use russh_sftp::protocol::{FileAttributes, OpenFlags, StatusCode};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncSeekExt, AsyncWrite, AsyncWriteExt, ReadBuf};
use tokio::runtime::Runtime;
use tokio::sync::Notify;

use crate::error::{local, network, refused, FiuuuError, Result};
use crate::keys::{read_private_key, EnclaveLogin, LoginError};
use crate::local;
use crate::path::is_safe_name;
use crate::session::{partial_path, Progress, MAX_DEPTH, MAX_ENTRIES, MAX_LISTING};
use crate::{
    join_remote_path, Credential, IdentityProblem, RemoteEntry, ServerAddress, ServerIdentity,
    TransferObserver, UploadOptions,
};

const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);
const LOGIN_TIMEOUT: Duration = Duration::from_secs(30);
/// Signing with the Secure Enclave can wait for the person holding the device.
const HARDWARE_LOGIN_TIMEOUT: Duration = Duration::from_secs(120);
const REQUEST_TIMEOUT: Duration = Duration::from_secs(45);
const BUFFER: usize = 256 * 1024;
/// Writes are sent sixteen at a time, so the end of a broken upload can have gaps.
/// Resuming steps back over everything that may have been in flight.
const RESUME_STEP_BACK: u64 = 16 * 256 * 1024;
const MAX_RESOLVED_LINKS: usize = 200;

/// The library reads a whole listing before it returns. This cuts off one that never ends.
#[derive(Clone)]
struct ListingLimit(Arc<AtomicU64>);

impl Default for ListingLimit {
    fn default() -> Self {
        Self(Arc::new(AtomicU64::new(u64::MAX)))
    }
}

impl ListingLimit {
    fn start(&self) {
        self.0.store(MAX_LISTING, Ordering::SeqCst);
    }

    fn stop(&self) {
        self.0.store(u64::MAX, Ordering::SeqCst);
    }

    fn spend(&self, bytes: u64) -> io::Result<()> {
        let spent = self.0.try_update(Ordering::SeqCst, Ordering::SeqCst, |left| {
            if left == u64::MAX { Some(left) } else { left.checked_sub(bytes) }
        });
        spent.map(|_| ()).map_err(|_| io::Error::other("the folder listing does not end"))
    }
}

struct Metered<S> {
    stream: S,
    limit: ListingLimit,
}

impl<S: AsyncRead + Unpin> AsyncRead for Metered<S> {
    fn poll_read(mut self: Pin<&mut Self>, context: &mut Context<'_>, buffer: &mut ReadBuf<'_>) -> Poll<io::Result<()>> {
        let before = buffer.filled().len();
        let result = Pin::new(&mut self.stream).poll_read(context, buffer);
        if let Poll::Ready(Ok(())) = result {
            self.limit.spend((buffer.filled().len() - before) as u64)?;
        }
        result
    }
}

impl<S: AsyncWrite + Unpin> AsyncWrite for Metered<S> {
    fn poll_write(mut self: Pin<&mut Self>, context: &mut Context<'_>, bytes: &[u8]) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.stream).poll_write(context, bytes)
    }

    fn poll_flush(mut self: Pin<&mut Self>, context: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_flush(context)
    }

    fn poll_shutdown(mut self: Pin<&mut Self>, context: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_shutdown(context)
    }
}

fn runtime() -> &'static Runtime {
    static RUNTIME: OnceLock<Runtime> = OnceLock::new();
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("fiuuu-sftp")
            .enable_all()
            .build()
            .expect("the system can start two threads")
    })
}

/// Compares the server's key with the approved one before anything else is sent.
struct HostKeyCheck {
    trusted: Option<String>,
    refused: Arc<Mutex<Option<ServerIdentity>>>,
}

impl client::Handler for HostKeyCheck {
    type Error = russh::Error;

    async fn check_server_key(&mut self, key: &PublicKeyOrCertificate) -> std::result::Result<bool, Self::Error> {
        let (fingerprint, algorithm) = match key {
            PublicKeyOrCertificate::PublicKey { key, .. } => (key.fingerprint(HashAlg::Sha256), key.algorithm()),
            PublicKeyOrCertificate::Certificate(certificate) => {
                (certificate.public_key().fingerprint(HashAlg::Sha256), certificate.algorithm())
            }
        };
        let fingerprint = fingerprint.to_string();
        if self.trusted.as_deref() == Some(fingerprint.as_str()) {
            return Ok(true);
        }
        *self.refused.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(ServerIdentity {
            fingerprint,
            algorithm: algorithm.to_string(),
            problem: IdentityProblem::FirstContact,
        });
        Ok(false)
    }
}

pub struct SftpConnection {
    handle: client::Handle<HostKeyCheck>,
    sftp: SftpSession,
    home: String,
    listing: ListingLimit,
    closed: AtomicBool,
    closing: Notify,
}

fn ssh(error: russh::Error) -> FiuuuError {
    match error {
        russh::Error::IO(error) => network(&error),
        russh::Error::NoCommonAlgo { .. } => {
            FiuuuError::EncryptionFailed { detail: "the server only offers outdated algorithms".into() }
        }
        russh::Error::ConnectionTimeout | russh::Error::KeepaliveTimeout | russh::Error::InactivityTimeout => {
            FiuuuError::TimedOut
        }
        _ => FiuuuError::ConnectionLost,
    }
}

fn sftp(error: SftpError) -> FiuuuError {
    match error {
        SftpError::Status(status) => match status.status_code {
            StatusCode::NoSuchFile => FiuuuError::NotFound,
            StatusCode::PermissionDenied => FiuuuError::PermissionDenied,
            StatusCode::OpUnsupported => FiuuuError::Unsupported,
            StatusCode::NoConnection | StatusCode::ConnectionLost => FiuuuError::ConnectionLost,
            _ => refused(&status.error_message),
        },
        SftpError::Timeout => FiuuuError::TimedOut,
        SftpError::Limited(detail) => refused(&detail),
        // The library reports a closed session as "unexpected behavior".
        SftpError::IO(_) | SftpError::UnexpectedPacket | SftpError::UnexpectedBehavior(_) => FiuuuError::ConnectionLost,
    }
}

/// The file type wraps server answers in `io::Error`.
fn remote_io(error: std::io::Error) -> FiuuuError {
    if let Some(answer) = error.get_ref().and_then(|inner| inner.downcast_ref::<SftpError>()) {
        return sftp(answer.clone());
    }
    match error.kind() {
        ErrorKind::PermissionDenied => FiuuuError::PermissionDenied,
        ErrorKind::NotFound => FiuuuError::NotFound,
        ErrorKind::Other => refused(&error.to_string()),
        _ => network(&error),
    }
}

async fn within<T>(limit: Duration, work: impl Future<Output = Result<T>>) -> Result<T> {
    tokio::time::timeout(limit, work).await.unwrap_or(Err(FiuuuError::TimedOut))
}

async fn open_socket(host: &str, port: u16) -> Result<tokio::net::TcpStream> {
    let addresses = tokio::time::timeout(CONNECT_TIMEOUT, tokio::net::lookup_host((host, port)))
        .await
        .map_err(|_| FiuuuError::TimedOut)?
        .map_err(|_| FiuuuError::HostUnreachable)?;
    for address in addresses.take(4) {
        if let Ok(Ok(socket)) = tokio::time::timeout(CONNECT_TIMEOUT, tokio::net::TcpStream::connect(address)).await {
            let _ = socket.set_nodelay(true);
            return Ok(socket);
        }
    }
    Err(FiuuuError::HostUnreachable)
}

fn entry(folder: &str, name: String, metadata: &FileAttributes) -> Result<RemoteEntry> {
    Ok(RemoteEntry {
        path: join_remote_path(folder, &name)?,
        name,
        is_directory: metadata.is_dir(),
        is_symlink: metadata.is_symlink(),
        size: metadata.size.filter(|_| !metadata.is_dir()),
        modified_at: metadata.mtime.map(i64::from),
        permissions: metadata.permissions.map(|mode| mode & 0o777),
    })
}

impl SftpConnection {
    pub fn connect(address: &ServerAddress, credential: &Credential) -> Result<Self> {
        runtime().block_on(Self::open(address, credential))
    }

    async fn open(address: &ServerAddress, credential: &Credential) -> Result<Self> {
        let socket = open_socket(&address.host, address.port).await?;
        let mut config = client::Config {
            keepalive_interval: Some(Duration::from_secs(15)),
            keepalive_max: 3,
            window_size: 8 * 1024 * 1024,
            ..Default::default()
        };
        // Leaves out `ssh-rsa`, which signs with SHA-1.
        config.preferred.key = Cow::Owned(
            config.preferred.key.iter().filter(|key| !matches!(key, Algorithm::Rsa { hash: None })).cloned().collect(),
        );

        let refused_key = Arc::new(Mutex::new(None));
        let check = HostKeyCheck { trusted: address.trusted_fingerprint.clone(), refused: refused_key.clone() };
        let connected = within(LOGIN_TIMEOUT, async {
            client::connect_stream(Arc::new(config), socket, check).await.map_err(ssh)
        })
        .await;
        let mut handle = connected.map_err(|error| {
            match refused_key.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).take() {
                Some(identity) if address.trusted_fingerprint.is_some() => FiuuuError::IdentityChanged { identity },
                Some(identity) => FiuuuError::IdentityUnknown { identity },
                None => error,
            }
        })?;

        let limit = match credential {
            Credential::HardwareKey { .. } => HARDWARE_LOGIN_TIMEOUT,
            _ => LOGIN_TIMEOUT,
        };
        within(limit, sign_in(&mut handle, &address.username, credential)).await?;

        within(LOGIN_TIMEOUT, async {
            let channel = handle.channel_open_session().await.map_err(ssh)?;
            channel.request_subsystem(true, "sftp").await.map_err(ssh)?;
            let listing = ListingLimit::default();
            let stream = Metered { stream: channel.into_stream(), limit: listing.clone() };
            let session = SftpSession::new(stream).await.map_err(sftp)?;
            session.set_timeout(REQUEST_TIMEOUT.as_secs());
            let home = session.canonicalize(".").await.ok().filter(|home| home.starts_with('/'));
            Ok((session, listing, home.unwrap_or_else(|| "/".into())))
        })
        .await
        .map(|(sftp, listing, home)| Self { handle, sftp, listing, home, closed: AtomicBool::new(false), closing: Notify::new() })
    }

    pub fn home(&self) -> &str {
        &self.home
    }

    pub fn disconnect(&self) {
        if !self.closed.swap(true, Ordering::SeqCst) {
            self.closing.notify_waiters();
            runtime().block_on(async {
                let goodbye = self.handle.disconnect(russh::Disconnect::ByApplication, "", "en");
                let _ = tokio::time::timeout(Duration::from_secs(1), goodbye).await;
            });
        }
    }

    /// Runs one operation and stops it when the session is disconnected.
    fn run<T>(&self, work: impl Future<Output = Result<T>>) -> Result<T> {
        runtime().block_on(async {
            let closing = self.closing.notified();
            tokio::pin!(closing);
            closing.as_mut().enable();
            if self.closed.load(Ordering::SeqCst) {
                return Err(FiuuuError::Cancelled);
            }
            tokio::select! {
                biased;
                () = closing => Err(FiuuuError::Cancelled),
                result = work => result,
            }
        })
    }

    pub fn list(&self, folder: &str) -> Result<Vec<RemoteEntry>> {
        self.run(self.read_folder(folder, true))
    }

    async fn read_folder(&self, folder: &str, resolve_links: bool) -> Result<Vec<RemoteEntry>> {
        self.listing.start();
        let items = self.sftp.read_dir(folder).await;
        self.listing.stop();
        let items = items.map_err(sftp)?;
        let mut entries = Vec::new();
        let mut links = 0;
        for item in items.take(MAX_ENTRIES) {
            let name = item.file_name();
            // A server must not be able to point the app outside the listed folder.
            if !is_safe_name(&name) {
                continue;
            }
            let mut found = entry(folder, name, &item.metadata())?;
            if resolve_links && found.is_symlink && links < MAX_RESOLVED_LINKS {
                links += 1;
                if let Ok(target) = self.sftp.metadata(&found.path).await {
                    found.is_directory = target.is_dir();
                    found.size = target.size.filter(|_| !target.is_dir());
                }
            }
            entries.push(found);
        }
        Ok(entries)
    }

    pub fn stat(&self, path: &str) -> Result<RemoteEntry> {
        self.run(async {
            let metadata = self.sftp.metadata(path).await.map_err(sftp)?;
            let name = path.trim_end_matches('/').rsplit('/').next().unwrap_or_default().to_owned();
            Ok(RemoteEntry { path: path.to_owned(), ..entry("/", if name.is_empty() { "root".into() } else { name }, &metadata)? })
        })
    }

    pub fn create_folder(&self, path: &str) -> Result<()> {
        self.run(async {
            match self.sftp.create_dir(path).await {
                Ok(()) => Ok(()),
                // Version 3 of the protocol has no "already exists" answer.
                Err(_) if self.sftp.symlink_metadata(path).await.is_ok() => Err(FiuuuError::AlreadyExists),
                Err(error) => Err(sftp(error)),
            }
        })
    }

    pub fn rename(&self, from: &str, to: &str) -> Result<()> {
        self.run(async {
            if self.sftp.symlink_metadata(to).await.is_ok() {
                return Err(FiuuuError::AlreadyExists);
            }
            self.sftp.rename(from, to).await.map_err(sftp)
        })
    }

    pub fn delete(&self, target: &RemoteEntry) -> Result<()> {
        self.run(async {
            // Ask again without following links: the listing may be old.
            let metadata = self.sftp.symlink_metadata(&target.path).await.map_err(sftp)?;
            if !metadata.is_dir() || metadata.is_symlink() {
                return self.sftp.remove_file(&target.path).await.map_err(sftp);
            }
            let mut pending = vec![(target.path.clone(), 0)];
            let mut folders = Vec::new();
            while let Some((folder, depth)) = pending.pop() {
                if depth > MAX_DEPTH {
                    return Err(refused("the folder is nested too deeply"));
                }
                for item in self.read_folder(&folder, false).await? {
                    if item.is_directory && !item.is_symlink {
                        pending.push((item.path, depth + 1));
                    } else {
                        self.sftp.remove_file(item.path).await.map_err(sftp)?;
                    }
                }
                folders.push(folder);
            }
            for folder in folders.into_iter().rev() {
                self.sftp.remove_dir(folder).await.map_err(sftp)?;
            }
            Ok(())
        })
    }

    pub fn remove_file(&self, path: &str) -> Result<()> {
        self.run(async { self.sftp.remove_file(path).await.map_err(sftp) })
    }

    pub fn set_permissions(&self, path: &str, mode: u32) -> Result<()> {
        self.run(async {
            let attributes = FileAttributes { permissions: Some(mode), ..FileAttributes::empty() };
            self.sftp.set_metadata(path, attributes).await.map_err(sftp)
        })
    }

    pub fn upload(
        &self,
        source: &str,
        target: &str,
        options: &UploadOptions,
        observer: Arc<dyn TransferObserver>,
    ) -> Result<u64> {
        self.run(async {
            let (mut file, total) = local::open_source(source)?;
            let old = self.sftp.symlink_metadata(target).await.ok();
            if old.is_some() && !options.replace_existing {
                return Err(FiuuuError::AlreadyExists);
            }
            let written = if options.write_directly { target.to_owned() } else { partial_path(target, &options.transfer_id)? };
            let mut offset = 0;
            if !options.write_directly {
                if let Ok(metadata) = self.sftp.symlink_metadata(&written).await {
                    if !metadata.is_regular() {
                        return Err(FiuuuError::AlreadyExists);
                    }
                    let kept = metadata.size.unwrap_or(0);
                    offset = if kept <= total { kept.saturating_sub(RESUME_STEP_BACK) } else { 0 };
                }
            }

            let mut flags = OpenFlags::CREATE | OpenFlags::WRITE;
            if offset == 0 {
                flags |= OpenFlags::TRUNCATE;
            }
            let mut remote = self.sftp.open_with_flags(&written, flags).await.map_err(sftp)?;
            if offset > 0 {
                local::seek(&mut file, offset)?;
                remote.seek(std::io::SeekFrom::Start(offset)).await.map_err(remote_io)?;
            }
            let mut progress = Progress::start(observer, offset, Some(total));
            let mut buffer = vec![0; BUFFER];
            let mut done = offset;
            loop {
                let count = file.read(&mut buffer).map_err(local)?;
                if count == 0 {
                    break;
                }
                remote.write_all(&buffer[..count]).await.map_err(remote_io)?;
                done += count as u64;
                progress.update(done);
            }
            remote.shutdown().await.map_err(remote_io)?;
            if done != total {
                return Err(FiuuuError::LocalFile { detail: "the file changed while it was being sent".into() });
            }
            if let Ok(metadata) = self.sftp.metadata(&written).await {
                if metadata.size.is_some_and(|size| size != total) {
                    let _ = self.sftp.remove_file(&written).await;
                    return Err(FiuuuError::SizeMismatch);
                }
            }
            if let Some(time) = options.modified_at.and_then(|time| u32::try_from(time).ok()) {
                let attributes = FileAttributes { atime: Some(time), mtime: Some(time), ..FileAttributes::empty() };
                let _ = self.sftp.set_metadata(&written, attributes).await;
            }
            if written != target {
                // A replaced script stays executable and a private file stays private.
                if let Some(mode) = old.as_ref().filter(|old| old.is_regular()).and_then(|old| old.permissions) {
                    let attributes = FileAttributes { permissions: Some(mode & 0o777), ..FileAttributes::empty() };
                    let _ = self.sftp.set_metadata(&written, attributes).await;
                }
                self.put_in_place(&written, target, old.is_some(), &options.transfer_id).await?;
            }
            progress.finish(total);
            Ok(done - offset)
        })
    }

    /// Moves the finished upload to its name. The old file is kept until the new one is there.
    async fn put_in_place(&self, partial: &str, target: &str, exists: bool, id: &str) -> Result<()> {
        if !exists {
            // Someone may have put a file there while this one was on its way.
            if self.sftp.symlink_metadata(target).await.is_ok() {
                return Err(FiuuuError::AlreadyExists);
            }
            return self.sftp.rename(partial, target).await.map_err(sftp);
        }
        let backup = partial_path(target, id)?.replace(".part", ".old");
        self.sftp.rename(target, &backup).await.map_err(sftp)?;
        if let Err(error) = self.sftp.rename(partial, target).await {
            let _ = self.sftp.rename(&backup, target).await;
            return Err(sftp(error));
        }
        let _ = self.sftp.remove_file(backup).await;
        Ok(())
    }

    pub fn download(
        &self,
        source: &str,
        destination: &str,
        resume: bool,
        observer: Arc<dyn TransferObserver>,
    ) -> Result<u64> {
        self.run(async {
            let metadata = self.sftp.metadata(source).await.map_err(sftp)?;
            if !metadata.is_regular() {
                return Err(FiuuuError::Unsupported);
            }
            let total = metadata.size;
            let kept = if resume { local::size(destination) } else { 0 };
            let offset = if total.is_some_and(|total| kept <= total) { kept } else { 0 };

            let mut remote = self.sftp.open(source).await.map_err(sftp)?;
            let mut file = local::open_destination(destination, offset)?;
            if offset > 0 {
                remote.seek(std::io::SeekFrom::Start(offset)).await.map_err(remote_io)?;
            }
            let mut progress = Progress::start(observer, offset, total);
            let mut buffer = vec![0; BUFFER];
            let mut done = offset;
            loop {
                let count = remote.read(&mut buffer).await.map_err(remote_io)?;
                if count == 0 {
                    break;
                }
                // A server could otherwise fill the device with a file it called small.
                if total.is_some_and(|total| done + count as u64 > total) {
                    return Err(FiuuuError::SizeMismatch);
                }
                file.write_all(&buffer[..count]).map_err(local)?;
                done += count as u64;
                progress.update(done);
            }
            file.sync_all().map_err(local)?;
            if total.is_some_and(|total| total != done) {
                return Err(FiuuuError::SizeMismatch);
            }
            progress.finish(done);
            Ok(done - offset)
        })
    }
}

async fn sign_in(handle: &mut client::Handle<HostKeyCheck>, user: &str, credential: &Credential) -> Result<()> {
    let result = match credential {
        Credential::Password { password } => {
            let result = handle.authenticate_password(user, password.as_str()).await.map_err(ssh)?;
            // Many servers ask for the same password through the interactive method only.
            match &result {
                AuthResult::Failure { remaining_methods, partial_success: false }
                    if remaining_methods.contains(&MethodKind::KeyboardInteractive)
                        && !remaining_methods.contains(&MethodKind::Password) =>
                {
                    return answer_password_prompt(handle, user, password).await;
                }
                _ => result,
            }
        }
        Credential::PrivateKey { text, passphrase } => {
            let key = read_private_key(text, passphrase.as_deref())?;
            let hash = if key.algorithm().is_rsa() {
                match handle.best_supported_rsa_hash().await.map_err(ssh)? {
                    Some(Some(hash)) => Some(hash),
                    None => Some(HashAlg::Sha512),
                    // The server can only verify SHA-1 signatures.
                    Some(None) => return Err(FiuuuError::KeyUnsupported),
                }
            } else {
                None
            };
            let key = PrivateKeyWithHashAlg::new(Arc::new(key), hash);
            handle.authenticate_publickey(user, key).await.map_err(ssh)?
        }
        Credential::HardwareKey { point, signer } => {
            let mut login = EnclaveLogin::new(point, signer.clone())?;
            let key = login.key.clone();
            handle.authenticate_publickey_with(user, key, None, &mut login).await.map_err(|error| match error {
                LoginError::Signer => FiuuuError::SignerFailed,
                LoginError::Connection => FiuuuError::ConnectionLost,
            })?
        }
    };
    if result.success() {
        Ok(())
    } else {
        Err(FiuuuError::AuthenticationRejected)
    }
}

async fn answer_password_prompt(handle: &mut client::Handle<HostKeyCheck>, user: &str, password: &str) -> Result<()> {
    let mut answered = false;
    let mut reply = handle.authenticate_keyboard_interactive_start(user, None).await.map_err(ssh)?;
    for _ in 0..4 {
        let answers = match reply {
            KeyboardInteractiveAuthResponse::Success => return Ok(()),
            KeyboardInteractiveAuthResponse::Failure { .. } => break,
            KeyboardInteractiveAuthResponse::InfoRequest { prompts, .. } => match prompts.as_slice() {
                [] => Vec::new(),
                // Only a hidden prompt is a password prompt, and it gets one answer.
                [prompt] if !prompt.echo && !answered => {
                    answered = true;
                    vec![password.to_owned()]
                }
                _ => break,
            },
        };
        reply = handle.authenticate_keyboard_interactive_respond(answers).await.map_err(ssh)?;
    }
    Err(FiuuuError::AuthenticationRejected)
}
