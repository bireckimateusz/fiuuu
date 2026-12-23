//! Checks against the public Rebex test server, which has a certificate the system trusts.
//! Run with `cargo test --test public_server -- --ignored`.

mod support;

use fiuuu_core::*;

#[test]
#[ignore = "needs the internet"]
fn trusts_a_public_certificate_without_asking() {
    for (protocol, port) in [(TransferProtocol::FtpsExplicit, 21), (TransferProtocol::FtpsImplicit, 990)] {
        let address = ServerAddress {
            protocol,
            host: "test.rebex.net".into(),
            port,
            username: "demo".into(),
            trusted_fingerprint: None,
        };
        let session = RemoteSession::connect(address.clone(), Credential::Password { password: "password".into() }).unwrap();
        assert!(session.list("/").unwrap().iter().any(|entry| entry.name == "readme.txt"));

        // A certificate approved by hand is not replaced silently by one the system trusts.
        let pinned = ServerAddress { trusted_fingerprint: Some("SHA256:something else".into()), ..address };
        let error = RemoteSession::connect(pinned, Credential::Password { password: "password".into() }).err().unwrap();
        assert!(matches!(error, FiuuuError::IdentityChanged { .. }), "{error:?}");
    }
}
