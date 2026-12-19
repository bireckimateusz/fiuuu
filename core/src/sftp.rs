use std::borrow::Cow;
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use russh::client;
use russh::keys::{Algorithm, HashAlg, PrivateKeyWithHashAlg, PublicKeyOrCertificate};
use russh_sftp::client::SftpSession;
use russh_sftp::protocol::{FileType, OpenFlags};
use tokio::io::{AsyncReadExt, AsyncWriteExt};

use crate::{RemoteEntry, SftpAuthMethod};

const CONNECT_TIMEOUT: Duration = Duration::from_secs(20);
const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(30);
const REQUEST_TIMEOUT: Duration = Duration::from_secs(60);

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("Invalid server address or path.")]
    InvalidInput,
    #[error("Could not reach the server: {0}")]
    Network(String),
    #[error("Authentication was rejected. Check the user name and password.")]
    Authentication,
    #[error("The private key could not be read, uses an unsupported algorithm, or has an invalid passphrase.")]
    InvalidPrivateKey,
    #[error("This server has not been approved yet. Fingerprint: {presented}")]
    UnknownHostKey { presented: String },
    #[error("The server identity changed. Expected {expected}; received {presented}.")]
    HostKeyChanged { expected: String, presented: String },
    #[error("The server rejected the operation: {0}")]
    Server(String),
    #[error("The local file could not be read or written: {0}")]
    LocalFile(String),
}

struct KeyProbe {
    expected: Option<String>,
    accept_any_for_probe: bool,
    seen: Arc<Mutex<Option<String>>>,
}

impl client::Handler for KeyProbe {
    type Error = russh::Error;

    async fn check_server_key(&mut self, key: &PublicKeyOrCertificate) -> Result<bool, Self::Error> {
        let fingerprint = key_fingerprint(key);
        *self.seen.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(fingerprint.clone());
        Ok(self.accept_any_for_probe || self.expected.as_deref() == Some(fingerprint.as_str()))
    }
}

struct Connection {
    handle: client::Handle<KeyProbe>,
    sftp: SftpSession,
    home: String,
}

impl Connection {
    async fn close(self) {
        let _ = self.handle.disconnect(russh::Disconnect::ByApplication, "", "en").await;
    }
}

fn key_fingerprint(key: &PublicKeyOrCertificate) -> String {
    match key {
        PublicKeyOrCertificate::PublicKey { key, .. } => key.fingerprint(HashAlg::Sha256).to_string(),
        PublicKeyOrCertificate::Certificate(certificate) => certificate.public_key().fingerprint(HashAlg::Sha256).to_string(),
    }
}

async fn timeout<T>(what: &str, duration: Duration, future: impl std::future::Future<Output = Result<T, russh::Error>>) -> Result<T, Error> {
    match tokio::time::timeout(duration, future).await {
        Ok(Ok(value)) => Ok(value),
        Ok(Err(error)) => Err(Error::Network(format!("{what}: {error}"))),
        Err(_) => Err(Error::Network(format!("{what}: timed out"))),
    }
}

async fn handshake(host: &str, port: u16, expected: Option<&str>, allow_new: bool) -> Result<(client::Handle<KeyProbe>, String), Error> {
    let host = host.trim();
    if host.is_empty() || host.contains('\0') || port == 0 {
        return Err(Error::InvalidInput);
    }

    let addresses: Vec<_> = tokio::time::timeout(CONNECT_TIMEOUT, tokio::net::lookup_host((host, port)))
        .await
        .map_err(|_| Error::Network("DNS lookup timed out".into()))?
        .map_err(|error| Error::Network(format!("DNS lookup failed: {error}")))?
        .collect();
    if addresses.is_empty() {
        return Err(Error::Network("DNS returned no addresses".into()));
    }

    let mut last_error = None;
    let mut socket = None;
    for address in addresses {
        match tokio::time::timeout(CONNECT_TIMEOUT, tokio::net::TcpStream::connect(address)).await {
            Ok(Ok(stream)) => {
                socket = Some(stream);
                break;
            }
            Ok(Err(error)) => last_error = Some(error.to_string()),
            Err(_) => last_error = Some("connection timed out".into()),
        }
    }
    let socket = socket.ok_or_else(|| Error::Network(last_error.unwrap_or_else(|| "connection failed".into())))?;
    let _ = socket.set_nodelay(true);

    let mut config = client::Config {
        keepalive_interval: Some(Duration::from_secs(20)),
        inactivity_timeout: Some(Duration::from_secs(120)),
        ..Default::default()
    };
    // Keep RSA SHA-2 keys while excluding the legacy RSA/SHA-1 `ssh-rsa` signature.
    config.preferred.key = Cow::Owned(
        config
            .preferred
            .key
            .iter()
            .filter(|algorithm| !matches!(algorithm, Algorithm::Rsa { hash: None }))
            .cloned()
            .collect(),
    );

    let seen = Arc::new(Mutex::new(None));
    let handler = KeyProbe {
        expected: expected.map(str::to_owned),
        accept_any_for_probe: allow_new,
        seen: seen.clone(),
    };
    let connected = timeout("SSH handshake", HANDSHAKE_TIMEOUT, client::connect_stream(Arc::new(config), socket, handler)).await;
    match connected {
        Ok(handle) => {
            let fingerprint = seen.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone().ok_or_else(|| Error::Network("the server did not present a host key".into()))?;
            Ok((handle, fingerprint))
        }
        Err(error) => {
            if let Some(presented) = seen.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone() {
                if let Some(expected) = expected {
                    return Err(Error::HostKeyChanged { expected: expected.to_owned(), presented });
                }
                if !allow_new {
                    return Err(Error::UnknownHostKey { presented });
                }
            }
            Err(error)
        }
    }
}

async fn connect(
    host: &str,
    port: u16,
    username: &str,
    auth_method: SftpAuthMethod,
    secret: &str,
    passphrase: Option<&str>,
    pinned: &str,
) -> Result<Connection, Error> {
    if username.trim().is_empty() || pinned.trim().is_empty() {
        return Err(Error::InvalidInput);
    }
    let (mut handle, _) = handshake(host, port, Some(pinned), false).await?;
    if secret.len() > 1_048_576 {
        return Err(Error::InvalidInput);
    }
    let authenticated = match auth_method {
        SftpAuthMethod::Password => tokio::time::timeout(HANDSHAKE_TIMEOUT, handle.authenticate_password(username.to_owned(), secret))
            .await
            .map_err(|_| Error::Network("SSH authentication timed out".into()))?
            .map_err(|error| Error::Network(format!("SSH authentication failed: {error}")))?
            .success(),
        SftpAuthMethod::PrivateKey => {
            let key = russh::keys::decode_secret_key(secret, passphrase).map_err(|_| Error::InvalidPrivateKey)?;
            let hash_alg = if key.algorithm().is_rsa() {
                if key.key_data().rsa().is_none_or(|rsa| rsa.key_size() < 3072) {
                    return Err(Error::InvalidPrivateKey);
                }
                match tokio::time::timeout(HANDSHAKE_TIMEOUT, handle.best_supported_rsa_hash()).await {
                    Ok(Ok(Some(Some(hash)))) => Some(hash),
                    Ok(Ok(None)) => Some(HashAlg::Sha512),
                    Ok(Ok(Some(None))) => return Err(Error::InvalidPrivateKey),
                    Ok(Err(error)) => return Err(Error::Network(format!("Could not negotiate an RSA signature: {error}"))),
                    Err(_) => return Err(Error::Network("RSA signature negotiation timed out".into())),
                }
            } else if key.algorithm() == Algorithm::Ed25519 {
                None
            } else {
                return Err(Error::InvalidPrivateKey);
            };
            let key = PrivateKeyWithHashAlg::new(Arc::new(key), hash_alg);
            tokio::time::timeout(HANDSHAKE_TIMEOUT, handle.authenticate_publickey(username.to_owned(), key))
                .await
                .map_err(|_| Error::Network("SSH authentication timed out".into()))?
                .map_err(|error| Error::Network(format!("SSH authentication failed: {error}")))?
                .success()
        }
    };
    if !authenticated {
        return Err(Error::Authentication);
    }

    let channel = tokio::time::timeout(HANDSHAKE_TIMEOUT, handle.channel_open_session())
        .await
        .map_err(|_| Error::Network("SFTP session timed out".into()))?
        .map_err(|error| Error::Network(format!("SFTP session failed: {error}")))?;
    tokio::time::timeout(HANDSHAKE_TIMEOUT, channel.request_subsystem(true, "sftp"))
        .await
        .map_err(|_| Error::Network("SFTP subsystem timed out".into()))?
        .map_err(|error| Error::Network(format!("SFTP subsystem failed: {error}")))?;
    let sftp = match tokio::time::timeout(HANDSHAKE_TIMEOUT, SftpSession::new(channel.into_stream())).await {
        Ok(Ok(sftp)) => sftp,
        Ok(Err(error)) => return Err(Error::Network(format!("SFTP initialization failed: {error}"))),
        Err(_) => return Err(Error::Network("SFTP initialization timed out".into())),
    };
    sftp.set_timeout(REQUEST_TIMEOUT.as_secs());
    let home = sftp.canonicalize(".").await.unwrap_or_else(|_| "/".to_owned());
    Ok(Connection { handle, sftp, home })
}

pub async fn probe_host_key(host: &str, port: u16) -> Result<String, Error> {
    let (handle, fingerprint) = handshake(host, port, None, true).await?;
    let _ = handle.disconnect(russh::Disconnect::ByApplication, "", "en").await;
    Ok(fingerprint)
}

fn remote_path(home: &str, path: &str) -> Result<String, Error> {
    if path.contains('\0') {
        return Err(Error::InvalidInput);
    }
    if path.starts_with('/') {
        Ok(path.to_owned())
    } else if path.is_empty() || path == "." {
        Ok(home.to_owned())
    } else if home == "/" {
        Ok(format!("/{path}"))
    } else {
        Ok(format!("{}/{}", home.trim_end_matches('/'), path))
    }
}

fn safe_name(name: &str) -> Result<(), Error> {
    if name.is_empty() || name == "." || name == ".." || name.contains('/') || name.contains('\0') {
        Err(Error::InvalidInput)
    } else {
        Ok(())
    }
}

fn random_token() -> Result<String, Error> {
    use ring::rand::SecureRandom;
    let mut bytes = [0u8; 12];
    ring::rand::SystemRandom::new()
        .fill(&mut bytes)
        .map_err(|_| Error::Network("could not read secure random bytes".into()))?;
    Ok(bytes.iter().map(|byte| format!("{byte:02x}")).collect())
}

fn remote_parent(path: &str) -> Result<(&str, &str), Error> {
    let (parent, name) = path.rsplit_once('/').unwrap_or(("", path));
    safe_name(name)?;
    Ok((parent, name))
}

pub async fn list(host: &str, port: u16, username: &str, method: SftpAuthMethod, secret: &str, passphrase: Option<&str>, path: &str, pinned: &str) -> Result<Vec<RemoteEntry>, Error> {
    let connection = connect(host, port, username, method, secret, passphrase, pinned).await?;
    let target = remote_path(&connection.home, path)?;
    let result = async {
        let mut directory = connection.sftp.read_dir(target.clone()).await.map_err(|error| Error::Server(error.to_string()))?;
        let mut entries = Vec::new();
        for item in &mut directory {
            let metadata = item.metadata();
            let file_type: FileType = item.file_type();
            let permissions = metadata.permissions.map(|value| format!("{:04o}", value & 0o7777)).unwrap_or_default();
            entries.push(RemoteEntry {
                name: item.file_name(),
                path: item.path(),
                is_directory: file_type.is_dir(),
                is_symlink: file_type.is_symlink(),
                size: metadata.size,
                modified_at: metadata.mtime.map(u64::from),
                permissions,
            });
        }
        entries.sort_by(|left, right| left.is_directory.cmp(&right.is_directory).reverse().then_with(|| left.name.to_lowercase().cmp(&right.name.to_lowercase())));
        Ok(entries)
    }
    .await;
    connection.close().await;
    result
}

pub async fn create_directory(host: &str, port: u16, username: &str, method: SftpAuthMethod, secret: &str, passphrase: Option<&str>, path: &str, pinned: &str) -> Result<(), Error> {
    let connection = connect(host, port, username, method, secret, passphrase, pinned).await?;
    let target = remote_path(&connection.home, path)?;
    remote_parent(&target)?;
    let result = connection.sftp.create_dir(target).await.map_err(|error| Error::Server(error.to_string()));
    connection.close().await;
    result
}

pub async fn rename(host: &str, port: u16, username: &str, method: SftpAuthMethod, secret: &str, passphrase: Option<&str>, path: &str, new_name: &str, pinned: &str) -> Result<(), Error> {
    safe_name(new_name)?;
    let connection = connect(host, port, username, method, secret, passphrase, pinned).await?;
    let source = remote_path(&connection.home, path)?;
    let (parent, _) = remote_parent(&source)?;
    let destination = if parent.is_empty() { format!("/{new_name}") } else { format!("{parent}/{new_name}") };
    let result = connection.sftp.rename(source, destination).await.map_err(|error| Error::Server(error.to_string()));
    connection.close().await;
    result
}

pub async fn delete(host: &str, port: u16, username: &str, method: SftpAuthMethod, secret: &str, passphrase: Option<&str>, path: &str, pinned: &str) -> Result<(), Error> {
    let connection = connect(host, port, username, method, secret, passphrase, pinned).await?;
    let target = remote_path(&connection.home, path)?;
    let result = async {
        let metadata = connection.sftp.symlink_metadata(target.clone()).await.map_err(|error| Error::Server(error.to_string()))?;
        if metadata.is_dir() {
            connection.sftp.remove_dir(target).await.map_err(|error| Error::Server(error.to_string()))
        } else {
            connection.sftp.remove_file(target).await.map_err(|error| Error::Server(error.to_string()))
        }
    }
    .await;
    connection.close().await;
    result
}

pub async fn upload(
    host: &str,
    port: u16,
    username: &str,
    method: SftpAuthMethod,
    secret: &str,
    passphrase: Option<&str>,
    local_path: &str,
    remote_directory: &str,
    remote_name: &str,
    pinned: &str,
) -> Result<(), Error> {
    safe_name(remote_name)?;
    let local_path = Path::new(local_path);
    let metadata = tokio::fs::metadata(local_path).await.map_err(|error| Error::LocalFile(error.to_string()))?;
    if !metadata.is_file() {
        return Err(Error::InvalidInput);
    }
    let connection = connect(host, port, username, method, secret, passphrase, pinned).await?;
    let directory = remote_path(&connection.home, remote_directory)?;
    let target = format!("{}/{}", directory.trim_end_matches('/'), remote_name);
    let token = random_token()?;
    let temporary = format!("{}/.fiuuu-{token}.partial", directory.trim_end_matches('/'));
    let result = async {
        if connection.sftp.try_exists(target.clone()).await.map_err(|error| Error::Server(error.to_string()))? {
            return Err(Error::Server("A file with that name already exists.".into()));
        }
        let mut local = tokio::fs::File::open(local_path).await.map_err(|error| Error::LocalFile(error.to_string()))?;
        let mut remote = connection.sftp.open_with_flags(&temporary, OpenFlags::CREATE | OpenFlags::EXCLUDE | OpenFlags::WRITE).await
            .map_err(|error| Error::Server(error.to_string()))?;
        let mut copied = 0u64;
        let mut buffer = vec![0u8; 128 * 1024];
        let transfer = async {
            loop {
                let count = local.read(&mut buffer).await.map_err(|error| Error::LocalFile(error.to_string()))?;
                if count == 0 { break; }
                remote.write_all(&buffer[..count]).await.map_err(|error| Error::Network(error.to_string()))?;
                copied += count as u64;
            }
            remote.shutdown().await.map_err(|error| Error::Network(error.to_string()))?;
            Ok::<(), Error>(())
        };
        match tokio::time::timeout(Duration::from_secs(60 * 60), transfer).await {
            Ok(Ok(())) => {}
            Ok(Err(error)) => {
                let _ = connection.sftp.remove_file(&temporary).await;
                return Err(error);
            }
            Err(_) => {
                let _ = connection.sftp.remove_file(&temporary).await;
                return Err(Error::Network("upload timed out".into()));
            }
        }
        if copied != metadata.len() {
            let _ = connection.sftp.remove_file(&temporary).await;
            return Err(Error::Network("the local file changed during upload".into()));
        }
        match connection.sftp.rename(&temporary, &target).await {
            Ok(()) => Ok(()),
            Err(error) => {
                let _ = connection.sftp.remove_file(&temporary).await;
                Err(Error::Server(error.to_string()))
            }
        }
    }
    .await;
    connection.close().await;
    result
}

pub async fn download(
    host: &str,
    port: u16,
    username: &str,
    method: SftpAuthMethod,
    secret: &str,
    passphrase: Option<&str>,
    remote_file_path: &str,
    local_destination: &str,
    pinned: &str,
) -> Result<(), Error> {
    let destination = Path::new(local_destination);
    if destination.exists() || destination.file_name().is_none() {
        return Err(Error::LocalFile("choose a new destination name".into()));
    }
    let parent = destination.parent().ok_or(Error::InvalidInput)?;
    let temporary = parent.join(format!(".fiuuu-{}-partial", random_token()?));
    let connection = connect(host, port, username, method, secret, passphrase, pinned).await?;
    let source = remote_path(&connection.home, remote_file_path)?;
    let result = async {
        let metadata = connection.sftp.symlink_metadata(source.clone()).await.map_err(|error| Error::Server(error.to_string()))?;
        if metadata.is_dir() || metadata.is_symlink() {
            return Err(Error::InvalidInput);
        }
        let mut remote = connection.sftp.open(source).await.map_err(|error| Error::Server(error.to_string()))?;
        let mut local = tokio::fs::OpenOptions::new().write(true).create_new(true).open(&temporary).await
            .map_err(|error| Error::LocalFile(error.to_string()))?;
        let mut copied = 0u64;
        let mut buffer = vec![0u8; 128 * 1024];
        let transfer = async {
            loop {
                let count = remote.read(&mut buffer).await.map_err(|error| Error::Network(error.to_string()))?;
                if count == 0 { break; }
                local.write_all(&buffer[..count]).await.map_err(|error| Error::LocalFile(error.to_string()))?;
                copied += count as u64;
            }
            local.sync_all().await.map_err(|error| Error::LocalFile(error.to_string()))?;
            Ok::<(), Error>(())
        };
        match tokio::time::timeout(Duration::from_secs(60 * 60), transfer).await {
            Ok(Ok(())) => {},
            Ok(Err(error)) => {
                let _ = tokio::fs::remove_file(&temporary).await;
                return Err(error);
            }
            Err(_) => {
                let _ = tokio::fs::remove_file(&temporary).await;
                return Err(Error::Network("download timed out".into()));
            }
        }
        if metadata.size.is_some_and(|expected| expected != copied) {
            let _ = tokio::fs::remove_file(&temporary).await;
            return Err(Error::Network("the downloaded size did not match the server listing".into()));
        }
        tokio::fs::rename(&temporary, destination).await.map_err(|error| {
            let _ = std::fs::remove_file(&temporary);
            Error::LocalFile(error.to_string())
        })
    }
    .await;
    connection.close().await;
    result
}
