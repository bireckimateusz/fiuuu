use std::io;

use crate::ServerIdentity;

/// What went wrong, in terms the app can explain and act on.
#[derive(Debug, Clone, PartialEq, thiserror::Error, uniffi::Error)]
pub enum FiuuuError {
    #[error("the server address is not valid")]
    InvalidAddress,
    #[error("the path is not valid")]
    InvalidPath,
    #[error("the server could not be reached")]
    HostUnreachable,
    #[error("the server did not answer in time")]
    TimedOut,
    #[error("the connection was lost")]
    ConnectionLost,
    #[error("the server identity has not been approved")]
    IdentityUnknown { identity: ServerIdentity },
    #[error("the server identity changed")]
    IdentityChanged { identity: ServerIdentity },
    #[error("the server does not offer encryption")]
    EncryptionUnavailable,
    #[error("a secure connection could not be set up: {detail}")]
    EncryptionFailed { detail: String },
    #[error("the user name or credential was rejected")]
    AuthenticationRejected,
    #[error("the private key could not be read")]
    KeyUnreadable,
    #[error("the private key needs its passphrase")]
    KeyPassphraseNeeded,
    #[error("the private key is too weak or its type is not supported")]
    KeyUnsupported,
    #[error("the hardware key did not sign the login")]
    SignerFailed,
    #[error("the file or folder does not exist")]
    NotFound,
    #[error("the server denied access")]
    PermissionDenied,
    #[error("an item with this name already exists")]
    AlreadyExists,
    #[error("the server does not support this operation")]
    Unsupported,
    #[error("the server refused the operation: {detail}")]
    ServerRefused { detail: String },
    #[error("a local file could not be used: {detail}")]
    LocalFile { detail: String },
    #[error("the transferred size does not match")]
    SizeMismatch,
    #[error("the operation was cancelled")]
    Cancelled,
}

pub type Result<T> = std::result::Result<T, FiuuuError>;

/// Server text is shown to the user, so it is reduced to one short printable line.
pub fn printable(text: &str) -> String {
    let line: String = text
        .chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .take(200)
        .collect();
    line.split_whitespace().collect::<Vec<_>>().join(" ")
}

pub fn refused(text: &str) -> FiuuuError {
    FiuuuError::ServerRefused { detail: printable(text) }
}

pub fn local(error: io::Error) -> FiuuuError {
    FiuuuError::LocalFile { detail: printable(&error.to_string()) }
}

pub fn network(error: &io::Error) -> FiuuuError {
    match error.kind() {
        io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock => FiuuuError::TimedOut,
        _ => FiuuuError::ConnectionLost,
    }
}
