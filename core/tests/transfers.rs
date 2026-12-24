//! The same file work against every kind of server.

mod support;

use std::fs;
use std::sync::Arc;
use std::time::{Duration, Instant};

use fiuuu_core::*;
use support::*;

/// `base` is where the server's folder appears to the client.
fn full_round(server: &Server, session: &RemoteSession, base: &str, has_modes: bool) {
    let files = Folder::new();
    let content = noise(3_000_001);
    let source = files.write("source", &content);
    let folder = join_remote_path(base, "Mecz 1; żółć").unwrap();
    let target = join_remote_path(&folder, "zdjęcie 01.jpg").unwrap();

    session.create_folder(&folder).unwrap();
    assert_eq!(session.create_folder(&folder), Err(FiuuuError::AlreadyExists));

    let watcher = Arc::new(Watcher::default());
    assert_eq!(session.upload(&source, &target, options("a1"), watcher.clone()).unwrap(), 3_000_001);
    assert_eq!(watcher.seen.lock().unwrap().last(), Some(&(3_000_001, Some(3_000_001))));
    assert_eq!(fs::read(server.root.path("Mecz 1; żółć/zdjęcie 01.jpg")).unwrap(), content);
    assert_eq!(session.upload(&source, &target, options("a2"), watcher.clone()), Err(FiuuuError::AlreadyExists));

    let listed = session.list(&folder).unwrap();
    assert_eq!(listed.len(), 1, "no partial files may stay behind: {listed:?}");
    assert_eq!((listed[0].path.as_str(), listed[0].size), (target.as_str(), Some(3_000_001)));
    assert_eq!(session.stat(&target).unwrap().size, Some(3_000_001));
    assert_eq!(session.stat(&join_remote_path(&folder, "brak").unwrap()), Err(FiuuuError::NotFound));

    // Replacing an existing file.
    let shorter = files.write("shorter", b"new");
    if has_modes {
        session.set_permissions(&target, 0o600).unwrap();
    }
    let replace = UploadOptions { replace_existing: true, ..options("a3") };
    session.upload(&shorter, &target, replace, watcher.clone()).unwrap();
    assert_eq!(fs::read(server.root.path("Mecz 1; żółć/zdjęcie 01.jpg")).unwrap(), b"new");
    let replaced = session.list(&folder).unwrap();
    assert_eq!(replaced.len(), 1);
    if has_modes {
        assert_eq!(replaced[0].permissions, Some(0o600), "a private file must stay private");
    }

    // An empty file is a file too.
    let empty = files.write("empty", b"");
    let empty_target = join_remote_path(&folder, "pusty").unwrap();
    session.upload(&empty, &empty_target, options("a4"), watcher.clone()).unwrap();
    assert_eq!(session.stat(&empty_target).unwrap().size, Some(0));

    // Download, whole and continued.
    fs::write(server.root.path("large.bin"), &content).unwrap();
    let large = join_remote_path(base, "large.bin").unwrap();
    let received = files.text("received");
    session.download(&large, &received, false, watcher.clone()).unwrap();
    assert_eq!(fs::read(&received).unwrap(), content);
    fs::write(&received, &content[..1_000_000]).unwrap();
    assert_eq!(session.download(&large, &received, true, watcher.clone()).unwrap(), 2_000_001);
    assert_eq!(fs::read(&received).unwrap(), content);

    // Renaming never replaces.
    let moved = join_remote_path(&folder, "po meczu.jpg").unwrap();
    assert_eq!(session.rename(&target, &empty_target), Err(FiuuuError::AlreadyExists));
    session.rename(&target, &moved).unwrap();

    if has_modes {
        session.set_permissions(&moved, 0o640).unwrap();
        let entry = session.list(&folder).unwrap().into_iter().find(|entry| entry.path == moved).unwrap();
        assert_eq!(entry.permissions, Some(0o640));
    }

    // Deleting a folder removes links, not what they point to.
    fs::create_dir_all(server.root.path("Mecz 1; żółć/a/b")).unwrap();
    fs::write(server.root.path("Mecz 1; żółć/a/b/c"), b"x").unwrap();
    std::os::unix::fs::symlink(server.root.path("large.bin"), server.root.path("Mecz 1; żółć/link")).unwrap();
    fs::create_dir_all(server.root.path("cel/a")).unwrap();
    fs::write(server.root.path("cel/a/wazne"), b"x").unwrap();
    std::os::unix::fs::symlink(server.root.path("cel"), server.root.path("Mecz 1; żółć/link do folderu")).unwrap();
    std::os::unix::fs::symlink(server.root.path("cel"), server.root.path("aktualny")).unwrap();
    for name in ["Mecz 1; żółć", "aktualny"] {
        let entry = session.list(base).unwrap().into_iter().find(|entry| entry.name == name).unwrap();
        session.delete(entry).unwrap();
        assert!(fs::symlink_metadata(server.root.path(name)).is_err());
    }
    assert!(server.root.path("cel/a/wazne").exists(), "deleting followed a link");
    assert!(server.root.path("large.bin").exists());
}

fn user_key(kind: &str, bits: &str, passphrase: &str) -> (Folder, String, String) {
    let folder = Folder::new();
    generate_key(&folder.path("id"), kind, bits, passphrase);
    let private = fs::read_to_string(folder.path("id")).unwrap();
    let public = fs::read_to_string(folder.path("id.pub")).unwrap();
    (folder, private, public)
}

fn key(text: &str, passphrase: Option<&str>) -> Credential {
    Credential::PrivateKey { text: text.into(), passphrase: passphrase.map(Into::into) }
}

#[test]
fn openssh_full_round() {
    let (_folder, private, public) = user_key("ed25519", "256", "");
    let server = openssh(&public);
    let session = server.sign_in(TransferProtocol::Sftp, &system_user(), || key(&private, None));
    full_round(&server, &session, &server.root.text(""), true);
}

#[test]
fn password_sftp_full_round() {
    let server = password_sftp("password");
    let session = server.sign_in(TransferProtocol::Sftp, "anna", password);
    full_round(&server, &session, "/", true);
}

#[test]
fn sftp_password_through_the_interactive_method() {
    let server = password_sftp("interactive");
    let session = server.sign_in(TransferProtocol::Sftp, "anna", password);
    assert_eq!(session.list("/").unwrap(), []);
}

#[test]
fn ftp_full_round() {
    let server = ftp("plain");
    let session = server.sign_in(TransferProtocol::Ftp, "anna", password);
    full_round(&server, &session, "/", true);
}

#[test]
fn old_ftp_full_round() {
    let server = ftp("list-only");
    let session = server.sign_in(TransferProtocol::Ftp, "anna", password);
    full_round(&server, &session, "/", false);
}

#[test]
fn explicit_ftps_full_round() {
    let server = ftp("explicit");
    let session = server.sign_in(TransferProtocol::FtpsExplicit, "anna", password);
    full_round(&server, &session, "/", true);
}

#[test]
fn implicit_ftps_full_round() {
    let server = ftp("implicit");
    let session = server.sign_in(TransferProtocol::FtpsImplicit, "anna", password);
    full_round(&server, &session, "/", true);
}

#[test]
fn agency_account_without_rename_takes_direct_uploads() {
    let server = ftp("plain");
    let session = server.sign_in(TransferProtocol::Ftp, "agency", || Credential::Password { password: "secret".into() });
    let files = Folder::new();
    let source = files.write("source", b"photo");
    assert_eq!(session.upload(&source, "/a.jpg", options("b1"), Arc::new(Watcher::default())), Err(FiuuuError::PermissionDenied));
    let direct = UploadOptions { write_directly: true, ..options("b2") };
    session.upload(&source, "/a.jpg", direct, Arc::new(Watcher::default())).unwrap();
    assert_eq!(fs::read(server.root.path("a.jpg")).unwrap(), b"photo");
}

#[test]
fn keeps_the_time_a_photo_was_taken() {
    let server = ftp("plain");
    let sftp = password_sftp("password");
    for (server, protocol) in [(&server, TransferProtocol::Ftp), (&sftp, TransferProtocol::Sftp)] {
        let session = server.sign_in(protocol, "anna", password);
        let files = Folder::new();
        let source = files.write("source", b"photo");
        let timed = UploadOptions { modified_at: Some(1_700_000_000), ..options("c1") };
        session.upload(&source, "/a.jpg", timed, Arc::new(Watcher::default())).unwrap();
        assert_eq!(session.stat("/a.jpg").unwrap().modified_at, Some(1_700_000_000), "{protocol:?}");
    }
}

#[test]
fn continues_a_broken_upload() {
    let content = noise(9_000_000);
    let ftp_server = ftp("explicit");
    let sftp_server = password_sftp("password");
    for (server, protocol) in [(&ftp_server, TransferProtocol::FtpsExplicit), (&sftp_server, TransferProtocol::Sftp)] {
        let session = server.sign_in(protocol, "anna", password);
        let files = Folder::new();
        let source = files.write("source", &content);
        let mut kept = content[..8_000_000].to_vec();
        if protocol == TransferProtocol::Sftp {
            // Parallel writes can leave gaps near the end.
            kept[7_000_000..7_100_000].fill(0);
        }
        fs::write(server.root.path(".fiuuu-d1.part"), kept).unwrap();
        let sent = session.upload(&source, "/big.bin", options("d1"), Arc::new(Watcher::default()));
        let sent = sent.unwrap_or_else(|error| panic!("{protocol:?}: {error:?}"));
        assert!(sent < 9_000_000, "{protocol:?} started over");
        assert!(fs::read(server.root.path("big.bin")).unwrap() == content, "{protocol:?}");
        assert!(!server.root.path(".fiuuu-d1.part").exists());
    }
}

/// The name is free when the upload starts and taken when it ends.
#[test]
fn a_file_that_appears_during_an_upload_is_not_replaced() {
    struct Rival(std::path::PathBuf);
    impl TransferObserver for Rival {
        // The first report comes after the name was checked, before anything is sent.
        fn progress(&self, _: u64, _: Option<u64>) {
            fs::write(&self.0, b"theirs").unwrap();
        }
    }
    let (sftp_server, ftp_server, list_only) = (password_sftp("password"), ftp("plain"), ftp("list-only"));
    for (server, protocol) in
        [(&sftp_server, TransferProtocol::Sftp), (&ftp_server, TransferProtocol::Ftp), (&list_only, TransferProtocol::Ftp)]
    {
        let session = server.sign_in(protocol, "anna", password);
        let files = Folder::new();
        let source = files.write("source", &noise(2_000_000));
        let there = server.root.path("index.php");
        let rival = Arc::new(Rival(there.clone()));
        assert_eq!(session.upload(&source, "/index.php", options("r1"), rival), Err(FiuuuError::AlreadyExists), "{protocol:?}");
        assert_eq!(fs::read(&there).unwrap(), b"theirs", "{protocol:?}");

        let replace = UploadOptions { replace_existing: true, ..options("r1") };
        session.upload(&source, "/index.php", replace, Arc::new(Watcher::default())).unwrap();
        assert!(fs::read(&there).unwrap() == noise(2_000_000), "{protocol:?}");
        assert_eq!(fs::read_dir(server.root.path("")).unwrap().count(), 1, "{protocol:?} left something behind");
    }
}

/// The app connects again after `ConnectionLost`, so a dead server must not look like a refusal.
#[test]
fn a_dead_server_is_a_lost_connection() {
    struct Kill(u32);
    impl TransferObserver for Kill {
        fn progress(&self, transferred: u64, _: Option<u64>) {
            if transferred > 0 {
                let _ = std::process::Command::new("kill").args(["-9", &self.0.to_string()]).status();
            }
        }
    }
    for protocol in [TransferProtocol::Sftp, TransferProtocol::FtpsExplicit, TransferProtocol::Ftp] {
        for step in ["list", "upload", "download"] {
            let server = match protocol {
                TransferProtocol::Sftp => password_sftp("password"),
                TransferProtocol::Ftp => ftp("plain"),
                _ => ftp("explicit"),
            };
            let session = server.sign_in(protocol, "anna", password);
            session.list("/").unwrap();
            let files = Folder::new();
            let big = |folder: &Folder| fs::File::create(folder.path("big")).unwrap().set_len(1 << 30).unwrap();
            let kill = Arc::new(Kill(server.process_id()));
            let result = match step {
                "list" => {
                    kill.progress(1, None);
                    std::thread::sleep(Duration::from_millis(300));
                    session.list("/").map(|_| ())
                }
                "upload" => {
                    big(&files);
                    session.upload(&files.text("big"), "/big", options("k1"), kill).map(|_| ())
                }
                _ => {
                    big(&server.root);
                    session.download("/big", &files.text("big"), false, kill).map(|_| ())
                }
            };
            assert_eq!(result, Err(FiuuuError::ConnectionLost), "{protocol:?} {step}");
        }
    }
}

#[test]
fn disconnect_stops_a_running_transfer() {
    let ftp_server = ftp("explicit");
    let sftp_server = password_sftp("password");
    for (server, protocol) in [(&ftp_server, TransferProtocol::FtpsExplicit), (&sftp_server, TransferProtocol::Sftp)] {
        struct Stop(std::sync::Mutex<Option<Arc<RemoteSession>>>);
        impl TransferObserver for Stop {
            fn progress(&self, transferred: u64, _: Option<u64>) {
                if transferred > 0 {
                    if let Some(session) = self.0.lock().unwrap().take() {
                        std::thread::spawn(move || session.disconnect());
                    }
                }
            }
        }
        let session = server.sign_in(protocol, "anna", password);
        let files = Folder::new();
        fs::File::create(files.path("source")).unwrap().set_len(4 << 30).unwrap();
        let start = Instant::now();
        let stop = Arc::new(Stop(std::sync::Mutex::new(Some(session.clone()))));
        assert_eq!(session.upload(&files.text("source"), "/big.bin", options("e1"), stop), Err(FiuuuError::Cancelled));
        assert!(start.elapsed() < Duration::from_secs(20), "{protocol:?}");
        assert_eq!(session.list("/"), Err(FiuuuError::Cancelled));

        // The next session can clean up.
        let session = server.sign_in(protocol, "anna", password);
        session.discard_partial("/big.bin", "e1").unwrap();
        assert_eq!(session.list("/").unwrap(), []);
    }
}

#[test]
fn many_small_files_over_one_ftps_session() {
    let server = ftp("explicit");
    let session = server.sign_in(TransferProtocol::FtpsExplicit, "anna", password);
    let files = Folder::new();
    for index in 0..40 {
        let source = files.write("source", format!("{index}").as_bytes());
        session.upload(&source, &format!("/{index}.txt"), options("f1"), Arc::new(Watcher::default())).unwrap();
    }
    assert_eq!(session.list("/").unwrap().len(), 40);
}

#[test]
fn signs_in_with_every_supported_key() {
    for (kind, bits, passphrase) in [("ed25519", "256", "hasło"), ("rsa", "2048", ""), ("ecdsa", "384", "")] {
        let (_folder, private, public) = user_key(kind, bits, passphrase);
        let server = openssh(&public);
        let session = server.sign_in(TransferProtocol::Sftp, &system_user(), || key(&private, Some(passphrase)));
        session.list(&server.root.text("")).unwrap();
        let described = describe_private_key(private, Some(passphrase.into())).unwrap();
        assert_eq!(described.authorized_key.split(' ').nth(1), public.split(' ').nth(1));
    }
}

#[test]
fn signs_in_with_a_hardware_key() {
    use ring::rand::SystemRandom;
    use ring::signature::{EcdsaKeyPair, KeyPair, ECDSA_P256_SHA256_ASN1_SIGNING};

    struct Enclave(EcdsaKeyPair);
    impl HardwareSigner for Enclave {
        fn sign(&self, message: Vec<u8>) -> Result<Vec<u8>, FiuuuError> {
            Ok(self.0.sign(&SystemRandom::new(), &message).unwrap().as_ref().to_vec())
        }
    }
    let random = SystemRandom::new();
    let document = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_ASN1_SIGNING, &random).unwrap();
    let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_ASN1_SIGNING, document.as_ref(), &random).unwrap();
    let point = pair.public_key().as_ref().to_vec();
    let public = hardware_public_key(point.clone(), "Fiuuu iPhone".into()).unwrap();
    assert!(public.authorized_key.starts_with("ecdsa-sha2-nistp256 ") && public.authorized_key.ends_with(" Fiuuu iPhone"));

    let server = openssh(&public.authorized_key);
    let signer = Arc::new(Enclave(pair));
    let credential = || Credential::HardwareKey { point: point.clone(), signer: signer.clone() };
    // Signatures vary in length with their leading bits, so one login proves too little.
    for _ in 0..12 {
        let session = server.sign_in(TransferProtocol::Sftp, &system_user(), credential);
        session.list(&server.root.text("")).unwrap();
    }
}
