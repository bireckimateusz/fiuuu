mod sftp;

uniffi::setup_scaffolding!();

use std::sync::OnceLock;

use zeroize::Zeroizing;

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum FiuuuError {
    #[error("Authentication was rejected.")]
    AuthenticationRejected,
    #[error("Verify the host key before continuing: {fingerprint}")]
    HostKeyNeedsApproval { fingerprint: String },
    #[error("The server identity changed. Expected {expected}; received {presented}.")]
    HostKeyChanged { expected: String, presented: String },
    #[error("{message}")]
    OperationFailed { message: String },
}

#[derive(Debug, Clone, Copy, uniffi::Enum)]
pub enum SftpAuthMethod {
    Password,
    PrivateKey,
}

#[derive(Debug, uniffi::Record)]
pub struct SftpAuth {
    pub method: SftpAuthMethod,
    pub secret: String,
    pub passphrase: Option<String>,
}

impl From<sftp::Error> for FiuuuError {
    fn from(error: sftp::Error) -> Self {
        match error {
            sftp::Error::Authentication => Self::AuthenticationRejected,
            sftp::Error::UnknownHostKey { presented } => Self::HostKeyNeedsApproval { fingerprint: presented },
            sftp::Error::HostKeyChanged { expected, presented } => Self::HostKeyChanged { expected, presented },
            other => Self::OperationFailed { message: other.to_string() },
        }
    }
}

#[derive(Debug, uniffi::Record)]
pub struct RemoteEntry {
    pub name: String,
    pub path: String,
    pub is_directory: bool,
    pub is_symlink: bool,
    pub size: Option<u64>,
    pub modified_at: Option<u64>,
    pub permissions: String,
}

fn runtime() -> Result<&'static tokio::runtime::Runtime, FiuuuError> {
    static RUNTIME: OnceLock<Result<tokio::runtime::Runtime, String>> = OnceLock::new();
    match RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .map_err(|error| error.to_string())
    }) {
        Ok(runtime) => Ok(runtime),
        Err(message) => Err(FiuuuError::OperationFailed {
            message: format!("Could not start the transfer engine: {message}"),
        }),
    }
}

fn protect_auth(auth: SftpAuth) -> (SftpAuthMethod, Zeroizing<String>, Option<Zeroizing<String>>) {
    let SftpAuth { method, secret, passphrase } = auth;
    (method, Zeroizing::new(secret), passphrase.map(Zeroizing::new))
}

#[uniffi::export]
pub fn probe_sftp_host_key(host: String, port: u16) -> Result<String, FiuuuError> {
    runtime()?.block_on(sftp::probe_host_key(&host, port)).map_err(Into::into)
}

#[uniffi::export]
pub fn list_sftp(
    host: String,
    port: u16,
    username: String,
    auth: SftpAuth,
    remote_path: String,
    pinned_host_key: String,
) -> Result<Vec<RemoteEntry>, FiuuuError> {
    let (method, secret, passphrase) = protect_auth(auth);
    runtime()?
        .block_on(sftp::list(&host, port, &username, method, secret.as_str(), passphrase.as_deref().map(String::as_str), &remote_path, &pinned_host_key))
        .map_err(Into::into)
}

#[uniffi::export]
pub fn create_sftp_directory(
    host: String,
    port: u16,
    username: String,
    auth: SftpAuth,
    remote_path: String,
    pinned_host_key: String,
) -> Result<(), FiuuuError> {
    let (method, secret, passphrase) = protect_auth(auth);
    runtime()?
        .block_on(sftp::create_directory(&host, port, &username, method, secret.as_str(), passphrase.as_deref().map(String::as_str), &remote_path, &pinned_host_key))
        .map_err(Into::into)
}

#[uniffi::export]
pub fn rename_sftp_item(
    host: String,
    port: u16,
    username: String,
    auth: SftpAuth,
    remote_path: String,
    destination_name: String,
    pinned_host_key: String,
) -> Result<(), FiuuuError> {
    let (method, secret, passphrase) = protect_auth(auth);
    runtime()?
        .block_on(sftp::rename(&host, port, &username, method, secret.as_str(), passphrase.as_deref().map(String::as_str), &remote_path, &destination_name, &pinned_host_key))
        .map_err(Into::into)
}

#[uniffi::export]
pub fn delete_sftp_item(
    host: String,
    port: u16,
    username: String,
    auth: SftpAuth,
    remote_path: String,
    pinned_host_key: String,
) -> Result<(), FiuuuError> {
    let (method, secret, passphrase) = protect_auth(auth);
    runtime()?
        .block_on(sftp::delete(&host, port, &username, method, secret.as_str(), passphrase.as_deref().map(String::as_str), &remote_path, &pinned_host_key))
        .map_err(Into::into)
}

#[uniffi::export]
pub fn upload_sftp_file(
    host: String,
    port: u16,
    username: String,
    auth: SftpAuth,
    local_path: String,
    remote_directory: String,
    remote_name: String,
    pinned_host_key: String,
) -> Result<(), FiuuuError> {
    let (method, secret, passphrase) = protect_auth(auth);
    runtime()?
        .block_on(sftp::upload(
            &host,
            port,
            &username,
            method,
            secret.as_str(),
            passphrase.as_deref().map(String::as_str),
            &local_path,
            &remote_directory,
            &remote_name,
            &pinned_host_key,
        ))
        .map_err(Into::into)
}

#[uniffi::export]
pub fn download_sftp_file(
    host: String,
    port: u16,
    username: String,
    auth: SftpAuth,
    remote_path: String,
    local_destination: String,
    pinned_host_key: String,
) -> Result<(), FiuuuError> {
    let (method, secret, passphrase) = protect_auth(auth);
    runtime()?
        .block_on(sftp::download(
            &host,
            port,
            &username,
            method,
            secret.as_str(),
            passphrase.as_deref().map(String::as_str),
            &remote_path,
            &local_destination,
            &pinned_host_key,
        ))
        .map_err(Into::into)
}


