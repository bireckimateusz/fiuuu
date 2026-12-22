use ring::digest;

/// Why the user has to decide about a server's identity.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum IdentityProblem {
    /// SSH keys have no issuer, so the first contact always needs approval.
    FirstContact,
    UntrustedIssuer,
    Expired,
    WrongHost,
    Other,
}

/// The SSH host key or TLS certificate a server presented.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ServerIdentity {
    /// `SHA256:` followed by the digest: base64 for SSH, hex pairs for certificates.
    /// These are the forms `ssh-keygen` and `openssl` print.
    pub fingerprint: String,
    pub algorithm: String,
    pub problem: IdentityProblem,
}

pub fn certificate_fingerprint(der: &[u8]) -> String {
    let digest = digest::digest(&digest::SHA256, der);
    let pairs: Vec<String> = digest.as_ref().iter().map(|byte| format!("{byte:02X}")).collect();
    format!("SHA256:{}", pairs.join(":"))
}
