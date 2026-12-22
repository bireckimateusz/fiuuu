//! vsftpd and ProFTPD as they run on real hosting, including the rule that a data
//! connection must resume the TLS session of the control connection.
//! Start them with `tests/servers/real_ftp_servers.sh`, then run with `-- --ignored`.

mod support;

use std::fs;
use std::sync::Arc;

use fiuuu_core::*;
use support::*;

fn round(protocol: TransferProtocol, port: u16) {
    let mut address =
        ServerAddress { protocol, host: "127.0.0.1".into(), port, username: "fiuuu".into(), trusted_fingerprint: None };
    let secret = || Credential::Password { password: "fiuuu-test".into() };
    if protocol != TransferProtocol::Ftp {
        address.trusted_fingerprint = Some(shown_identity(&address, secret()).fingerprint);
    }
    let session = RemoteSession::connect(address, secret()).unwrap();
    let files = Folder::new();
    let content = noise(5_000_000);
    let source = files.write("source", &content);
    let watcher = Arc::new(Watcher::default());
    let at = |folder: &str, name: &str| join_remote_path(folder, name).unwrap();

    let folder = at(&session.home(), &format!("Mecz żółć {port}"));
    session.create_folder(&folder).unwrap();
    // Several files in a row: every one needs a new data connection.
    for number in 0..5 {
        let target = at(&folder, &format!("zdjęcie {number}.jpg"));
        session.upload(&source, &target, options(&format!("r{number}")), watcher.clone()).unwrap();
    }
    let listed = session.list(&folder).unwrap();
    assert_eq!(listed.len(), 5, "{listed:?}");
    assert!(listed.iter().all(|entry| entry.size == Some(5_000_000)), "{listed:?}");

    let first = at(&folder, "zdjęcie 0.jpg");
    let received = files.text("received");
    fs::write(&received, &content[..2_000_000]).unwrap();
    assert_eq!(session.download(&first, &received, true, watcher.clone()).unwrap(), 3_000_000);
    assert_eq!(fs::read(&received).unwrap(), content);

    session.rename(&first, &at(&folder, "po meczu.jpg")).unwrap();
    assert_eq!(session.stat(&first), Err(FiuuuError::NotFound));
    let parent = remote_parent(&folder);
    let entry = session.list(&parent).unwrap().into_iter().find(|entry| entry.path == folder).unwrap();
    session.delete(entry).unwrap();
    assert!(session.list(&parent).unwrap().iter().all(|entry| entry.path != folder));
}

#[test]
#[ignore = "needs real servers"]
fn vsftpd() {
    round(TransferProtocol::FtpsExplicit, 2121);
}

#[test]
#[ignore = "needs real servers"]
fn proftpd() {
    round(TransferProtocol::FtpsExplicit, 2122);
}

#[test]
#[ignore = "needs real servers"]
fn proftpd_without_encryption() {
    round(TransferProtocol::Ftp, 2123);
}
