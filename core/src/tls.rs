use std::net::TcpStream;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{verify_tls12_signature, verify_tls13_signature, CryptoProvider};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{CertificateError, ClientConfig, DigitallySignedStruct, Error as TlsError, SignatureScheme};
use suppaftp::{FtpError, FtpResult, RustlsConnector, TlsConnector, TlsStream};

use crate::error::{FiuuuError, Result};
use crate::identity::{certificate_fingerprint, IdentityProblem, ServerIdentity};

const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(20);

pub type SecureStream = <RustlsConnector as TlsConnector>::Stream;

/// Accepts what the operating system trusts, or the one certificate the user approved.
#[derive(Debug)]
pub struct CertificateCheck {
    system: Arc<dyn ServerCertVerifier>,
    provider: Arc<CryptoProvider>,
    trusted: Option<String>,
    refused: Mutex<Option<FiuuuError>>,
}

impl CertificateCheck {
    /// The reason the last certificate was refused, once.
    pub fn failure(&self) -> Option<FiuuuError> {
        self.refused.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).take()
    }

    fn refuse(&self, reason: FiuuuError) {
        *self.refused.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(reason);
    }
}

impl ServerCertVerifier for CertificateCheck {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        server_name: &ServerName<'_>,
        ocsp_response: &[u8],
        now: UnixTime,
    ) -> std::result::Result<ServerCertVerified, TlsError> {
        let error = match self.system.verify_server_cert(end_entity, intermediates, server_name, ocsp_response, now) {
            Ok(verified) => match &self.trusted {
                // The user approved one certificate by hand. Any other one needs a new decision,
                // even when this device trusts whoever signed it.
                Some(trusted) if *trusted != certificate_fingerprint(end_entity) => {
                    TlsError::InvalidCertificate(CertificateError::ApplicationVerificationFailure)
                }
                _ => return Ok(verified),
            },
            Err(error) => error,
        };
        if matches!(error, TlsError::InvalidCertificate(CertificateError::Revoked)) {
            self.refuse(FiuuuError::EncryptionFailed { detail: "the certificate was revoked".into() });
            return Err(error);
        }
        let fingerprint = certificate_fingerprint(end_entity);
        if self.trusted.as_deref() == Some(fingerprint.as_str()) {
            return Ok(ServerCertVerified::assertion());
        }
        let problem = match &error {
            TlsError::InvalidCertificate(reason) => match reason {
                CertificateError::Expired | CertificateError::ExpiredContext { .. } => IdentityProblem::Expired,
                CertificateError::NotValidForName | CertificateError::NotValidForNameContext { .. } => IdentityProblem::WrongHost,
                CertificateError::UnknownIssuer => IdentityProblem::UntrustedIssuer,
                _ => IdentityProblem::Other,
            },
            _ => IdentityProblem::Other,
        };
        let identity = ServerIdentity { fingerprint, algorithm: "X.509".into(), problem };
        self.refuse(if self.trusted.is_some() {
            FiuuuError::IdentityChanged { identity }
        } else {
            FiuuuError::IdentityUnknown { identity }
        });
        Err(error)
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, TlsError> {
        verify_tls12_signature(message, cert, dss, &self.provider.signature_verification_algorithms)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, TlsError> {
        verify_tls13_signature(message, cert, dss, &self.provider.signature_verification_algorithms)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.provider.signature_verification_algorithms.supported_schemes()
    }
}

/// One TLS configuration for the control and data connections of a session, so they can share
/// the TLS session that many FTPS servers require.
pub struct TlsSetup {
    connector: RustlsConnector,
    check: Arc<CertificateCheck>,
}

impl TlsSetup {
    pub fn new(trusted: Option<String>) -> Result<Self> {
        let failed = |error: TlsError| FiuuuError::EncryptionFailed { detail: error.to_string() };
        // The other provider brings a CMake build for every platform. Its one gain here is a
        // post-quantum key exchange, which FTPS servers do not offer.
        #[allow(deprecated)]
        let provider = Arc::new(rustls::crypto::ring::default_provider());
        let system = Arc::new(rustls_platform_verifier::Verifier::new(provider.clone()).map_err(failed)?);
        let check = Arc::new(CertificateCheck { system, provider: provider.clone(), trusted, refused: Mutex::new(None) });
        let config = ClientConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()
            .map_err(failed)?
            .dangerous()
            .with_custom_certificate_verifier(check.clone())
            .with_no_client_auth();
        Ok(Self { connector: RustlsConnector::from(Arc::new(config)), check })
    }

    pub fn check(&self) -> Arc<CertificateCheck> {
        self.check.clone()
    }
}

impl std::fmt::Debug for TlsSetup {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("TlsSetup")
    }
}

impl TlsConnector for TlsSetup {
    type Stream = SecureStream;

    fn connect(&self, domain: &str, socket: TcpStream) -> FtpResult<SecureStream> {
        let io = FtpError::ConnectionError;
        let limits = (socket.read_timeout().map_err(io)?, socket.write_timeout().map_err(io)?);
        socket.set_read_timeout(Some(HANDSHAKE_TIMEOUT)).map_err(io)?;
        socket.set_write_timeout(Some(HANDSHAKE_TIMEOUT)).map_err(io)?;
        let mut stream = self.connector.connect(domain, socket)?;
        // Finish the handshake here, so nothing is written before the certificate was checked.
        let tls = stream.mut_ref();
        while tls.conn.is_handshaking() {
            tls.conn.complete_io(&mut tls.sock).map_err(|error| {
                if error.kind() == std::io::ErrorKind::InvalidData {
                    FtpError::SecureError(error.to_string())
                } else {
                    FtpError::ConnectionError(error)
                }
            })?;
        }
        let limits = (limits.0.or(Some(Duration::from_secs(45))), limits.1.or(Some(Duration::from_secs(45))));
        tls.sock.set_read_timeout(limits.0).map_err(io)?;
        tls.sock.set_write_timeout(limits.1).map_err(io)?;
        Ok(stream)
    }
}
