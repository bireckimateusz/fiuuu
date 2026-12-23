//! What a hostile network or server must not achieve.

mod support;

use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpListener;
use std::sync::mpsc;
use std::sync::Arc;
use std::time::Duration;

use fiuuu_core::*;
use support::*;

/// Answers each received line with the next reply and records everything it was sent.
fn scripted(greeting: &'static str, replies: &'static [&'static str]) -> (u16, mpsc::Receiver<Vec<u8>>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let (send, receive) = mpsc::channel();
    std::thread::spawn(move || {
        let (mut socket, _) = listener.accept().unwrap();
        socket.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
        let mut heard = Vec::new();
        socket.write_all(greeting.as_bytes()).unwrap();
        let mut reader = BufReader::new(socket.try_clone().unwrap());
        for reply in replies {
            let mut line = Vec::new();
            if reader.read_until(b'\n', &mut line).unwrap_or(0) == 0 {
                break;
            }
            heard.extend(line);
            let _ = socket.write_all(reply.as_bytes());
        }
        let _ = reader.read_to_end(&mut heard);
        let _ = send.send(heard);
    });
    (port, receive)
}

fn local(protocol: TransferProtocol, port: u16) -> ServerAddress {
    ServerAddress { protocol, host: "127.0.0.1".into(), port, username: "anna".into(), trusted_fingerprint: None }
}

fn error(address: ServerAddress, credential: Credential) -> FiuuuError {
    RemoteSession::connect(address, credential).err().expect("the connection must fail")
}

fn hides_the_login(heard: &[u8]) {
    let text = String::from_utf8_lossy(heard);
    assert!(!text.contains("USER") && !text.contains("PASS") && !text.contains("anna") && !text.contains(PASSWORD), "{text}");
}

#[test]
fn never_logs_in_when_the_server_refuses_encryption() {
    for reply in ["500 what?\r\n", "502 no\r\n", "530 log in first\r\n", "421 bye\r\n"] {
        let replies: &'static [&'static str] = Vec::leak(vec![reply]);
        let (port, heard) = scripted("220 hello\r\n", replies);
        assert_eq!(error(local(TransferProtocol::FtpsExplicit, port), password()), FiuuuError::EncryptionUnavailable);
        hides_the_login(&heard.recv().unwrap());
    }
}

#[test]
fn ignores_answers_injected_before_encryption() {
    let (port, heard) = scripted("220 hello\r\n", &["234 go\r\n230 already logged in\r\n200 ok\r\n"]);
    let error = error(local(TransferProtocol::FtpsExplicit, port), password());
    assert!(matches!(error, FiuuuError::EncryptionFailed { .. } | FiuuuError::ConnectionLost | FiuuuError::TimedOut), "{error:?}");
    hides_the_login(&heard.recv().unwrap());
}

#[test]
fn shows_an_untrusted_certificate_before_the_login() {
    for (mode, protocol) in [("explicit", TransferProtocol::FtpsExplicit), ("implicit", TransferProtocol::FtpsImplicit)] {
        let server = ftp(mode);
        let identity = shown_identity(&server.address(protocol, "anna"), password());
        assert!(identity.fingerprint.starts_with("SHA256:") && identity.fingerprint.len() == 7 + 32 * 3 - 1);
        assert_ne!(identity.problem, IdentityProblem::FirstContact);
    }
}

#[test]
fn stops_when_the_identity_changes() {
    let ftps = ftp("explicit");
    let sftp = password_sftp("password");
    for (server, protocol) in [(&ftps, TransferProtocol::FtpsExplicit), (&sftp, TransferProtocol::Sftp)] {
        let mut address = server.address(protocol, "anna");
        let real = shown_identity(&address, password());
        address.trusted_fingerprint = Some("SHA256:something else".into());
        match error(address, password()) {
            FiuuuError::IdentityChanged { identity } => assert_eq!(identity.fingerprint, real.fingerprint),
            other => panic!("{protocol:?}: {other:?}"),
        }
    }
}

#[test]
fn shows_the_same_ssh_fingerprint_as_openssh() {
    let server = password_sftp("password");
    let identity = shown_identity(&server.address(TransferProtocol::Sftp, "anna"), password());
    let output = std::process::Command::new("ssh-keygen").args(["-lf", &server.keys.text("host.pub")]).output().unwrap();
    assert!(String::from_utf8(output.stdout).unwrap().contains(&identity.fingerprint));
    assert_eq!(identity.problem, IdentityProblem::FirstContact);
}

#[test]
fn reports_a_rejected_login() {
    let wrong = || Credential::Password { password: "wrong".into() };
    let plain = ftp("plain");
    assert_eq!(error(plain.address(TransferProtocol::Ftp, "anna"), wrong()), FiuuuError::AuthenticationRejected);
    for mode in ["password", "interactive"] {
        let sftp = password_sftp(mode);
        let mut address = sftp.address(TransferProtocol::Sftp, "anna");
        address.trusted_fingerprint = Some(shown_identity(&address, wrong()).fingerprint);
        assert_eq!(error(address, wrong()), FiuuuError::AuthenticationRejected);
    }
}

#[test]
fn refuses_input_that_could_smuggle_a_command() {
    let server = ftp("plain");
    let session = server.sign_in(TransferProtocol::Ftp, "anna", password);
    std::fs::write(server.root.path("keep"), b"x").unwrap();
    assert_eq!(session.create_folder("/a\r\nDELE keep"), Err(FiuuuError::InvalidPath));
    assert_eq!(session.set_permissions("/a\nDELE keep", 0o644), Err(FiuuuError::InvalidPath));
    let files = Folder::new();
    let source = files.write("source", b"x");
    let id = UploadOptions { transfer_id: "a\r\nDELE keep".into(), ..options("") };
    assert_eq!(session.upload(&source, "/b", id, Arc::new(Watcher::default())), Err(FiuuuError::InvalidPath));
    assert!(server.root.path("keep").exists());

    let mut address = server.address(TransferProtocol::Ftp, "anna\r\nDELE keep");
    assert_eq!(error(address.clone(), password()), FiuuuError::InvalidAddress);
    address.username = "anna".into();
    let smuggled = Credential::Password { password: "x\r\nDELE keep".into() };
    assert_eq!(error(address, smuggled), FiuuuError::AuthenticationRejected);
}

#[test]
fn survives_servers_that_talk_nonsense() {
    for greeting in ["", "\0\0\0\0", "SSH-2.0-x\r\nnot a packet", "220-\r\n220-\r\n", "999 \r\n", "ż\r\n"] {
        for protocol in [TransferProtocol::Sftp, TransferProtocol::Ftp, TransferProtocol::FtpsExplicit, TransferProtocol::FtpsImplicit] {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let port = listener.local_addr().unwrap().port();
            std::thread::spawn(move || {
                for socket in listener.incoming().take(2).flatten() {
                    let mut socket = socket;
                    let _ = socket.write_all(greeting.as_bytes());
                    let _ = socket.shutdown(std::net::Shutdown::Write);
                }
            });
            error(local(protocol, port), password());
        }
    }
}

#[test]
fn stores_no_more_than_the_server_announced() {
    let ftp_server = ftp("liar");
    let sftp_server = password_sftp("liar");
    for (server, protocol) in [(&ftp_server, TransferProtocol::Ftp), (&sftp_server, TransferProtocol::Sftp)] {
        std::fs::write(server.root.path("small.txt"), noise(2_000_000)).unwrap();
        let session = server.sign_in(protocol, "anna", password);
        let files = Folder::new();
        let received = files.text("received");
        let result = session.download("/small.txt", &received, false, Arc::new(Watcher::default()));
        assert_eq!(result, Err(FiuuuError::SizeMismatch), "{protocol:?}");
        assert!(std::fs::metadata(&received).unwrap().len() <= 10, "{protocol:?}");
    }
}

#[test]
fn stops_reading_a_listing_without_an_end() {
    let server = password_sftp("liar");
    let session = server.sign_in(TransferProtocol::Sftp, "anna", password);
    assert_eq!(session.list("/short").unwrap().len(), 1);
    assert!(session.list("/endless").is_err());
}

#[test]
fn reports_an_unreachable_server() {
    let port = TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
    assert_eq!(error(local(TransferProtocol::Sftp, port), password()), FiuuuError::HostUnreachable);
    assert_eq!(error(local(TransferProtocol::FtpsExplicit, port), password()), FiuuuError::HostUnreachable);
}
