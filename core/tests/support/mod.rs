#![allow(dead_code)] // Each test file uses a part of this.

use std::fs;
use std::io::{BufRead, BufReader};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use fiuuu_core::*;

pub const PASSWORD: &str = "tajne hasło";

/// A folder that is removed when the test ends.
pub struct Folder(PathBuf);

impl Folder {
    pub fn new() -> Self {
        static COUNT: AtomicU32 = AtomicU32::new(0);
        let name = format!("fiuuu-test-{}-{}", std::process::id(), COUNT.fetch_add(1, Ordering::Relaxed));
        let path = std::env::temp_dir().join(name);
        fs::create_dir_all(&path).unwrap();
        Self(path.canonicalize().unwrap())
    }

    pub fn path(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }

    pub fn text(&self, name: &str) -> String {
        self.path(name).to_str().unwrap().to_owned()
    }

    pub fn write(&self, name: &str, bytes: &[u8]) -> String {
        fs::write(self.path(name), bytes).unwrap();
        self.text(name)
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

pub struct Server {
    process: Child,
    pub port: u16,
    pub root: Folder,
    pub keys: Folder,
}

impl Server {
    /// Lets a running transfer end the server.
    pub fn process_id(&self) -> u32 {
        self.process.id()
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.process.kill();
        let _ = self.process.wait();
    }
}

fn run(program: &str, arguments: &[&str]) {
    let output = Command::new(program).args(arguments).stdin(Stdio::null()).output().unwrap();
    assert!(output.status.success(), "{program}: {}", String::from_utf8_lossy(&output.stderr));
}

pub fn generate_key(path: &Path, kind: &str, bits: &str, passphrase: &str) {
    run("ssh-keygen", &["-q", "-t", kind, "-b", bits, "-N", passphrase, "-f", path.to_str().unwrap()]);
}

pub fn python_server(script: &str, arguments: &[&str]) -> (Child, u16) {
    let python = std::env::var("FIUUU_TEST_PYTHON").unwrap_or_else(|_| "python3".into());
    let script = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/servers").join(script);
    let mut process =
        Command::new(python).arg(script).args(arguments).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().unwrap();
    let mut line = String::new();
    BufReader::new(process.stdout.take().unwrap()).read_line(&mut line).unwrap();
    let port = line.trim().parse().expect("install tests/servers/requirements.txt and set FIUUU_TEST_PYTHON");
    (process, port)
}

pub fn ftp(mode: &str) -> Server {
    let (root, keys) = (Folder::new(), Folder::new());
    let mut arguments = vec![root.text(""), mode.to_owned()];
    if mode == "explicit" || mode == "implicit" {
        let (key, certificate, both) = (keys.text("key"), keys.text("certificate"), keys.text("both.pem"));
        run("openssl", &["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=localhost", "-keyout", &key, "-out", &certificate]);
        fs::write(&both, fs::read_to_string(key).unwrap() + &fs::read_to_string(certificate).unwrap()).unwrap();
        arguments.push(both);
    }
    let (process, port) = python_server("ftp_server.py", &arguments.iter().map(String::as_str).collect::<Vec<_>>());
    Server { process, port, root, keys }
}

pub fn password_sftp(mode: &str) -> Server {
    let (root, keys) = (Folder::new(), Folder::new());
    generate_key(&keys.path("host"), "ed25519", "256", "");
    let (process, port) = python_server("sftp_server.py", &[&root.text(""), &keys.text("host"), mode]);
    Server { process, port, root, keys }
}

/// The OpenSSH server that comes with the system, run as the current user.
pub fn openssh(authorized: &str) -> Server {
    let (root, keys) = (Folder::new(), Folder::new());
    generate_key(&keys.path("host"), "ed25519", "256", "");
    let allowed = keys.write("allowed", authorized.as_bytes());
    let port = TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
    let config = keys.write(
        "config",
        format!(
            "Port {port}\nListenAddress 127.0.0.1\nHostKey {}\nAuthorizedKeysFile {allowed}\nPidFile none\n\
             StrictModes no\nUsePAM no\nPasswordAuthentication no\nKbdInteractiveAuthentication no\n\
             Subsystem sftp internal-sftp\n",
            keys.text("host")
        )
        .as_bytes(),
    );
    let process =
        Command::new("/usr/sbin/sshd").args(["-D", "-e", "-f", &config]).stderr(Stdio::null()).spawn().unwrap();
    for _ in 0..100 {
        if TcpStream::connect(("127.0.0.1", port)).is_ok() {
            break;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    Server { process, port, root, keys }
}

pub fn system_user() -> String {
    let output = Command::new("id").arg("-un").output().unwrap();
    String::from_utf8(output.stdout).unwrap().trim().to_owned()
}

impl Server {
    pub fn address(&self, protocol: TransferProtocol, username: &str) -> ServerAddress {
        ServerAddress { protocol, host: "127.0.0.1".into(), port: self.port, username: username.into(), trusted_fingerprint: None }
    }

    /// Connects the way the app does: the first try shows the identity, the second trusts it.
    pub fn sign_in(&self, protocol: TransferProtocol, username: &str, credential: impl Fn() -> Credential) -> Arc<RemoteSession> {
        let mut address = self.address(protocol, username);
        if protocol != TransferProtocol::Ftp {
            address.trusted_fingerprint = Some(shown_identity(&address, credential()).fingerprint);
        }
        RemoteSession::connect(address, credential()).unwrap()
    }
}

pub fn shown_identity(address: &ServerAddress, credential: Credential) -> ServerIdentity {
    match RemoteSession::connect(address.clone(), credential) {
        Err(FiuuuError::IdentityUnknown { identity }) => identity,
        Err(other) => panic!("expected an unknown identity, got {other:?}"),
        Ok(_) => panic!("an unknown identity was accepted"),
    }
}

pub fn password() -> Credential {
    Credential::Password { password: PASSWORD.into() }
}

pub fn options(id: &str) -> UploadOptions {
    UploadOptions { transfer_id: id.into(), replace_existing: false, write_directly: false, modified_at: None }
}

/// Collects progress and can act on it.
#[derive(Default)]
pub struct Watcher {
    pub seen: Mutex<Vec<(u64, Option<u64>)>>,
}

impl TransferObserver for Watcher {
    fn progress(&self, transferred: u64, total: Option<u64>) {
        self.seen.lock().unwrap().push((transferred, total));
    }
}

pub fn noise(length: usize) -> Vec<u8> {
    let mut state = 7_u64;
    (0..length)
        .map(|_| {
            state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            (state >> 56) as u8
        })
        .collect()
}
