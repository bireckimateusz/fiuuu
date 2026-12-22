//! File transfer over SFTP, FTPS and FTP behind one session type.
//!
//! Every exported call blocks. The app runs each session on its own queue.

mod error;
mod ftp;
mod identity;
mod keys;
mod local;
mod path;
mod session;
mod sftp;
mod tls;

pub use error::FiuuuError;
pub use identity::{IdentityProblem, ServerIdentity};
pub use keys::{describe_private_key, hardware_public_key, HardwareSigner, PublicKeyInfo};
pub use path::{join_remote_path, remote_parent};
pub use session::{
    Credential, RemoteEntry, RemoteSession, ServerAddress, TransferObserver, TransferProtocol,
    UploadOptions,
};

uniffi::setup_scaffolding!();
