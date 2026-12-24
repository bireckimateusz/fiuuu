//! FTP and FTPS. With FTPS the password is sent only after the certificate was accepted,
//! and there is no path that falls back to an unencrypted login.

use std::io::{ErrorKind, Read, Write};
use std::net::{Shutdown, SocketAddr, TcpStream, ToSocketAddrs};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use suppaftp::list::{File as ListedFile, ListParser, PosixPexQuery};
use suppaftp::types::FileType;
use suppaftp::{DataStream, FtpError, FtpResult, ImplFtpStream, Mode, Status, TlsStream, TransferStream};

use crate::error::{local, network, printable, refused, FiuuuError, Result};
use crate::local;
use crate::path::is_safe_name;
use crate::session::{partial_path, Progress, MAX_DEPTH, MAX_ENTRIES, MAX_LISTING};
use crate::tls::{CertificateCheck, SecureStream, TlsSetup};
use crate::{
    join_remote_path, remote_parent, Credential, RemoteEntry, ServerAddress, TransferObserver,
    TransferProtocol, UploadOptions,
};

const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);
const IO_TIMEOUT: Duration = Duration::from_secs(45);
const BUFFER: usize = 128 * 1024;

type Client = ImplFtpStream<SecureStream>;
type Data = TransferStream<SecureStream>;

/// Lets another thread stop the session, and remembers why TLS refused a connection.
#[derive(Clone)]
pub struct FtpHandle {
    sockets: Arc<Sockets>,
    check: Option<Arc<CertificateCheck>>,
    home: String,
}

#[derive(Default)]
struct Sockets {
    closed: AtomicBool,
    control: Mutex<Option<TcpStream>>,
    data: Mutex<Option<TcpStream>>,
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

impl Sockets {
    fn close(&self) {
        self.closed.store(true, Ordering::SeqCst);
        self.shut_down();
    }

    fn shut_down(&self) {
        for slot in [&self.data, &self.control] {
            if let Some(socket) = lock(slot).take() {
                let _ = socket.shutdown(Shutdown::Both);
            }
        }
    }

    fn check(&self) -> Result<()> {
        if self.closed.load(Ordering::SeqCst) { Err(FiuuuError::Cancelled) } else { Ok(()) }
    }

    /// The server learns that an upload ended when the last copy of the socket closes.
    fn release_data(&self) {
        lock(&self.data).take();
    }
}

impl FtpHandle {
    pub fn home(&self) -> &str {
        &self.home
    }

    pub fn disconnect(&self) {
        self.sockets.close();
    }

    /// Replaces a broken-socket error with its real cause.
    pub fn explain<T>(&self, result: Result<T>) -> Result<T> {
        result.map_err(|error| {
            if self.sockets.closed.load(Ordering::SeqCst) {
                return FiuuuError::Cancelled;
            }
            self.check.as_ref().and_then(|check| check.failure()).unwrap_or(error)
        })
    }
}

pub struct FtpSession {
    client: Client,
    sockets: Arc<Sockets>,
    machine_listing: bool,
    sets_time: bool,
}

fn prepare(socket: &TcpStream) {
    let _ = socket.set_nodelay(true);
    let _ = socket.set_read_timeout(Some(IO_TIMEOUT));
    let _ = socket.set_write_timeout(Some(IO_TIMEOUT));
    let keepalive = socket2::TcpKeepalive::new().with_time(Duration::from_secs(30)).with_interval(Duration::from_secs(30));
    let _ = socket2::SockRef::from(socket).set_tcp_keepalive(&keepalive);
}

fn open_socket(host: &str, port: u16) -> Result<TcpStream> {
    let addresses = (host, port).to_socket_addrs().map_err(|_| FiuuuError::HostUnreachable)?;
    for address in addresses.take(4) {
        if let Ok(socket) = TcpStream::connect_timeout(&address, CONNECT_TIMEOUT) {
            prepare(&socket);
            return Ok(socket);
        }
    }
    Err(FiuuuError::HostUnreachable)
}

fn failure(error: FtpError) -> FiuuuError {
    match error {
        FtpError::ConnectionError(error) => network(&error),
        FtpError::SecureError(detail) => FiuuuError::EncryptionFailed { detail: printable(&detail) },
        FtpError::UnexpectedResponse(response) => {
            let text = String::from_utf8_lossy(&response.body);
            let text = text.trim_start_matches(|c: char| c.is_ascii_digit() || c == ' ' || c == '-');
            // One code covers a missing file and a denied one, so the text has to decide.
            let lower = text.to_lowercase();
            match response.status {
                Status::NotLoggedIn | Status::InvalidCredentials => FiuuuError::AuthenticationRejected,
                Status::NotAvailable => FiuuuError::ConnectionLost,
                Status::BadCommand | Status::NotImplemented | Status::CommandNotImplemented => FiuuuError::Unsupported,
                Status::FileUnavailable if ["permission", "denied", "privilege", "not allowed"].iter().any(|word| lower.contains(word)) => FiuuuError::PermissionDenied,
                Status::FileUnavailable
                    if ["no such", "not found", "not exist", "cannot find", "can't find", "can't open"]
                        .iter()
                        .any(|phrase| lower.contains(phrase)) =>
                {
                    FiuuuError::NotFound
                }
                _ => refused(text),
            }
        }
        FtpError::BadResponse | FtpError::InvalidAddress(_) => refused("unreadable answer"),
        FtpError::DataConnectionAlreadyOpen => FiuuuError::ConnectionLost,
    }
}

impl FtpSession {
    pub fn connect(address: &ServerAddress, credential: &Credential) -> Result<(Self, FtpHandle)> {
        let Credential::Password { password } = credential else {
            return Err(FiuuuError::KeyUnsupported);
        };
        if password.chars().any(|c| matches!(c, '\r' | '\n' | '\0')) {
            return Err(FiuuuError::AuthenticationRejected);
        }
        let secure = address.protocol != TransferProtocol::Ftp;
        let setup = if secure { Some(TlsSetup::new(address.trusted_fingerprint.clone())?) } else { None };
        let sockets = Arc::new(Sockets::default());
        let mut handle = FtpHandle { sockets: sockets.clone(), check: setup.as_ref().map(TlsSetup::check), home: "/".into() };
        let result = Self::open(address, password, setup, sockets);
        let (session, home) = handle.explain(result)?;
        handle.home = home;
        Ok((session, handle))
    }

    fn open(address: &ServerAddress, password: &str, setup: Option<TlsSetup>, sockets: Arc<Sockets>) -> Result<(Self, String)> {
        let host = address.host.as_str();
        let socket = open_socket(host, address.port)?;
        let peer = socket.peer_addr().map_err(|error| network(&error))?;
        let keep = |socket: &TcpStream| *lock(&sockets.control) = socket.try_clone().ok();

        let mut client = match (address.protocol, setup) {
            (TransferProtocol::FtpsExplicit, Some(setup)) => {
                keep(&socket);
                let plain = Client::connect_with_stream(socket).map_err(failure)?;
                plain.into_secure(setup, host).map_err(|error| match error {
                    // Refusing here is what keeps the password off an unencrypted line.
                    FtpError::UnexpectedResponse(_) => FiuuuError::EncryptionUnavailable,
                    other => failure(other),
                })?
            }
            (TransferProtocol::FtpsImplicit, Some(setup)) => {
                drop(socket);
                let client = Client::connect_secure_implicit(peer, setup, host).map_err(failure)?;
                keep(&client.get_ref());
                client
            }
            (TransferProtocol::Ftp, None) => {
                keep(&socket);
                Client::connect_with_stream(socket).map_err(failure)?
            }
            _ => return Err(FiuuuError::EncryptionUnavailable),
        };

        client.login(address.username.as_str(), password).map_err(|error| match error {
            FtpError::UnexpectedResponse(response) if response.status != Status::NotAvailable => {
                FiuuuError::AuthenticationRejected
            }
            other => failure(other),
        })?;
        if address.protocol == TransferProtocol::FtpsImplicit {
            client.custom_command("PBSZ 0", &[Status::CommandOk]).map_err(failure)?;
            client.custom_command("PROT P", &[Status::CommandOk]).map_err(failure)?;
        }
        client.transfer_type(FileType::Binary).map_err(failure)?;

        let features = client.feat().unwrap_or_default();
        let has = |name: &str| features.keys().any(|key| key.eq_ignore_ascii_case(name));
        let (machine_listing, sets_time, utf8) = (has("MLST") || has("MLSD"), has("MFMT"), has("UTF8"));
        if utf8 {
            let _ = client.opts("UTF8", Some("ON"));
        }
        // Permissions are often left out of machine listings until they are asked for.
        let offered = features.iter().find(|(name, _)| name.eq_ignore_ascii_case("MLST")).and_then(|(_, facts)| facts.as_deref());
        if offered.is_some_and(|facts| facts.to_ascii_lowercase().contains("unix.mode")) {
            let _ = client.opts("MLST", Some("type;size;modify;UNIX.mode;"));
        }

        // IPv6 has no other passive mode. On IPv4 the server's idea of its own address is ignored:
        // it is often a private one, and a hostile server could use it to probe another host.
        client.set_mode(if peer.is_ipv6() { Mode::ExtendedPassive } else { Mode::Passive });
        client.set_passive_nat_workaround(true);
        let data_sockets = sockets.clone();
        let client = client.passive_stream_builder(move |target: SocketAddr| {
            let socket = TcpStream::connect_timeout(&target, CONNECT_TIMEOUT).map_err(FtpError::ConnectionError)?;
            prepare(&socket);
            *lock(&data_sockets.data) = socket.try_clone().ok();
            Ok(socket)
        });

        let mut session = Self { client, sockets, machine_listing, sets_time };
        let home = session.client.pwd().ok().filter(|home| crate::path::check(home).is_ok()).unwrap_or_else(|| "/".into());
        Ok((session, home))
    }

    /// Opens a data connection, lets `work` use it and reads the server's final answer.
    fn with_data<T>(
        &mut self,
        open: impl FnOnce(&mut Client) -> FtpResult<Data>,
        work: impl FnOnce(&mut Data, &Sockets) -> Result<T>,
    ) -> Result<T> {
        let sockets = self.sockets.clone();
        let mut data = match open(&mut self.client) {
            Ok(data) => data,
            Err(error) => {
                sockets.release_data();
                return Err(failure(error));
            }
        };
        match work(&mut data, &sockets) {
            Ok(value) => {
                sockets.release_data();
                data.finish().map_err(failure)?;
                Ok(value)
            }
            Err(error) => {
                // The answers that follow a broken transfer are ambiguous. Start a new session.
                sockets.shut_down();
                drop(data);
                Err(error)
            }
        }
    }

    pub fn list(&mut self, folder: &str) -> Result<Vec<RemoteEntry>> {
        self.sockets.check()?;
        self.client.cwd(folder).map_err(failure)?;
        if !self.machine_listing {
            return self.list_as_text(folder);
        }
        let listing = match self.read_listing("MLSD") {
            Err(FiuuuError::Unsupported | FiuuuError::NotFound | FiuuuError::ServerRefused { .. }) => return self.list_as_text(folder),
            other => other?,
        };
        Ok(listing.lines().filter_map(|line| parse_mlsd(folder, line).or_else(|| parse_list(folder, line))).take(MAX_ENTRIES).collect())
    }

    /// Lists the folder the session is in with the older command, whose answer has no fixed form.
    fn list_as_text(&mut self, folder: &str) -> Result<Vec<RemoteEntry>> {
        let listing = match self.read_listing("LIST -a") {
            // Not every server accepts options here.
            Err(FiuuuError::Unsupported | FiuuuError::NotFound | FiuuuError::ServerRefused { .. }) => self.read_listing("LIST")?,
            other => other?,
        };
        Ok(listing.lines().filter_map(|line| parse_list(folder, line)).take(MAX_ENTRIES).collect())
    }

    /// Lists a folder before deleting from it. Many servers describe a link to a folder as a
    /// folder in the machine listing, and entering it would delete files somewhere else.
    /// The older listing shows links, so a folder counts as one only when both agree.
    fn list_with_links(&mut self, folder: &str) -> Result<Vec<RemoteEntry>> {
        let mut entries = self.list(folder)?;
        if self.machine_listing && entries.iter().any(|entry| entry.is_directory) {
            let shown = self.list_as_text(folder)?;
            for entry in entries.iter_mut().filter(|entry| entry.is_directory) {
                match shown.iter().find(|other| other.name == entry.name) {
                    Some(other) if other.is_symlink => entry.is_symlink = true,
                    Some(other) if other.is_directory => {}
                    _ => return Err(refused(&format!("cannot tell whether {} is a folder or a link", printable(&entry.name)))),
                }
            }
        }
        Ok(entries)
    }

    fn read_listing(&mut self, command: &str) -> Result<String> {
        self.with_data(
            |client| client.custom_data_command(command, &[Status::AlreadyOpen, Status::AboutToSend]).map(|(_, data)| data),
            |data, _| {
                let mut bytes = Vec::new();
                match data.take(MAX_LISTING).read_to_end(&mut bytes) {
                    // The answer on the control channel says whether the list was complete.
                    Err(error) if error.kind() != ErrorKind::UnexpectedEof => return Err(network(&error)),
                    _ => {}
                }
                Ok(String::from_utf8_lossy(&bytes).into_owned())
            },
        )
    }

    pub fn stat(&mut self, path: &str) -> Result<RemoteEntry> {
        self.sockets.check()?;
        let name = path.trim_end_matches('/').rsplit('/').next().unwrap_or_default().to_owned();
        match self.client.size(path) {
            Ok(size) => {
                let modified_at = self.client.mdtm(path).ok().map(|time| time.and_utc().timestamp());
                Ok(RemoteEntry {
                    name,
                    path: path.to_owned(),
                    is_directory: false,
                    is_symlink: false,
                    size: Some(size as u64),
                    modified_at,
                    permissions: None,
                })
            }
            Err(FtpError::ConnectionError(error)) => Err(network(&error)),
            // Folders have no size, and some servers do not know the command.
            Err(_) => self
                .list(&remote_parent(path))?
                .into_iter()
                .find(|entry| entry.name == name)
                .ok_or(FiuuuError::NotFound),
        }
    }

    fn exists(&mut self, path: &str) -> Result<bool> {
        match self.stat(path) {
            Ok(_) => Ok(true),
            Err(FiuuuError::ConnectionLost | FiuuuError::TimedOut | FiuuuError::Cancelled) => Err(FiuuuError::ConnectionLost),
            Err(_) => Ok(false),
        }
    }

    pub fn create_folder(&mut self, path: &str) -> Result<()> {
        self.sockets.check()?;
        match self.client.mkdir(path).map_err(failure) {
            Err(FiuuuError::ServerRefused { .. }) if self.exists(path)? => Err(FiuuuError::AlreadyExists),
            other => other,
        }
    }

    pub fn rename(&mut self, from: &str, to: &str) -> Result<()> {
        self.sockets.check()?;
        // Many FTP servers replace the target without asking.
        if self.exists(to)? {
            return Err(FiuuuError::AlreadyExists);
        }
        self.client.rename(from, to).map_err(failure)
    }

    pub fn delete(&mut self, target: &RemoteEntry) -> Result<()> {
        self.sockets.check()?;
        // The listing on the screen may be old, and it may not know about links.
        let is_folder = target.is_directory
            && !target.is_symlink
            && self
                .list_with_links(&remote_parent(&target.path))?
                .iter()
                .find(|entry| entry.path == target.path)
                .map(|entry| entry.is_directory && !entry.is_symlink)
                .ok_or(FiuuuError::NotFound)?;
        if !is_folder {
            return self.remove_file(&target.path);
        }
        let mut pending = vec![(target.path.clone(), 0)];
        let mut folders = Vec::new();
        while let Some((folder, depth)) = pending.pop() {
            if depth > MAX_DEPTH {
                return Err(refused("the folder is nested too deeply"));
            }
            for item in self.list_with_links(&folder)? {
                self.sockets.check()?;
                if item.is_directory && !item.is_symlink {
                    pending.push((item.path, depth + 1));
                } else {
                    self.remove_file(&item.path)?;
                }
            }
            folders.push(folder);
        }
        self.client.cwd("/").map_err(failure)?;
        for folder in folders.iter().rev() {
            self.client.rmdir(folder).map_err(failure)?;
        }
        Ok(())
    }

    pub fn remove_file(&mut self, path: &str) -> Result<()> {
        self.sockets.check()?;
        self.client.rm(path).map_err(failure)
    }

    pub fn set_permissions(&mut self, path: &str, mode: u32) -> Result<()> {
        self.sockets.check()?;
        self.client
            .custom_command(format!("SITE CHMOD {mode:03o} {path}"), &[Status::CommandOk, Status::RequestedFileActionOk])
            .map(|_| ())
            .map_err(failure)
    }

    pub fn upload(
        &mut self,
        source: &str,
        target: &str,
        options: &UploadOptions,
        observer: Arc<dyn TransferObserver>,
    ) -> Result<u64> {
        self.sockets.check()?;
        let (mut file, total) = local::open_source(source)?;
        let exists = self.exists(target)?;
        if exists && !options.replace_existing {
            return Err(FiuuuError::AlreadyExists);
        }
        let written = if options.write_directly { target.to_owned() } else { partial_path(target, &options.transfer_id)? };
        let kept = if options.write_directly { 0 } else { self.client.size(&written).map(|size| size as u64).unwrap_or(0) };
        let offset = if kept <= total { kept } else { 0 };
        local::seek(&mut file, offset)?;

        let mut progress = Progress::start(observer, offset, Some(total));
        let done = self.with_data(
            |client| if offset > 0 { client.append_with_stream(&written) } else { client.put_with_stream(&written) },
            |data, sockets| {
                let mut buffer = vec![0; BUFFER];
                let mut done = offset;
                loop {
                    sockets.check()?;
                    let count = file.read(&mut buffer).map_err(local)?;
                    if count == 0 {
                        break;
                    }
                    data.write_all(&buffer[..count]).map_err(|error| network(&error))?;
                    done += count as u64;
                    progress.update(done);
                }
                data.flush().map_err(|error| network(&error))?;
                finish_upload(data);
                Ok(done)
            },
        )?;
        if done != total {
            return Err(FiuuuError::LocalFile { detail: "the file changed while it was being sent".into() });
        }
        if let Ok(size) = self.client.size(&written) {
            if size as u64 != total {
                let _ = self.client.rm(&written);
                return Err(FiuuuError::SizeMismatch);
            }
        }
        if let Some(stamp) = options.modified_at.filter(|_| self.sets_time).and_then(ftp_time) {
            let _ = self.client.custom_command(format!("MFMT {stamp} {written}"), &[Status::File, Status::CommandOk, Status::RequestedFileActionOk]);
        }
        if written != target {
            if exists {
                // A replaced script stays executable and a private file stays private.
                let old = self.list(&remote_parent(target))?.into_iter().find(|entry| entry.path == target);
                if let Some(mode) = old.and_then(|entry| entry.permissions) {
                    let _ = self.set_permissions(&written, mode);
                }
            }
            self.put_in_place(&written, target, exists, &options.transfer_id)?;
        }
        progress.finish(total);
        Ok(done - offset)
    }

    /// Moves the finished upload to its name. The old file is kept until the new one is there.
    fn put_in_place(&mut self, partial: &str, target: &str, exists: bool, id: &str) -> Result<()> {
        if !exists {
            // Someone may have put a file there while this one was on its way, and many servers would replace it.
            if self.exists(target)? {
                return Err(FiuuuError::AlreadyExists);
            }
            return self.client.rename(partial, target).map_err(failure);
        }
        let backup = partial_path(target, id)?.replace(".part", ".old");
        self.client.rename(target, &backup).map_err(failure)?;
        if let Err(error) = self.client.rename(partial, target) {
            let _ = self.client.rename(&backup, &target.to_owned());
            return Err(failure(error));
        }
        let _ = self.client.rm(&backup);
        Ok(())
    }

    pub fn download(
        &mut self,
        source: &str,
        destination: &str,
        resume: bool,
        observer: Arc<dyn TransferObserver>,
    ) -> Result<u64> {
        self.sockets.check()?;
        let total = match self.stat(source) {
            Ok(entry) => entry.size,
            // A server may allow a download and still hide the listing.
            Err(FiuuuError::ServerRefused { .. } | FiuuuError::Unsupported | FiuuuError::NotFound | FiuuuError::PermissionDenied) => None,
            Err(error) => return Err(error),
        };
        let kept = if resume { local::size(destination) } else { 0 };
        let mut offset = if total.is_some_and(|total| kept <= total) { kept } else { 0 };
        if offset > 0 && self.client.resume_transfer(offset as usize).is_err() {
            offset = 0;
        }

        let mut file = None;
        let done = self.with_data(
            |client| client.retr_as_stream(source),
            |data, sockets| {
                // Opened only now, so a refused download leaves no empty file behind.
                let file = file.insert(local::open_destination(destination, offset)?);
                let mut progress = Progress::start(observer, offset, total);
                let mut buffer = vec![0; BUFFER];
                let mut done = offset;
                loop {
                    sockets.check()?;
                    let count = match data.read(&mut buffer) {
                        // Servers often skip the TLS goodbye. That is safe only when the size proves the end.
                        Err(error) if error.kind() == ErrorKind::UnexpectedEof && total == Some(done) => 0,
                        other => other.map_err(|error| network(&error))?,
                    };
                    if count == 0 {
                        break;
                    }
                    // A server could otherwise fill the device with a file it called small.
                    if total.is_some_and(|total| done + count as u64 > total) {
                        return Err(FiuuuError::SizeMismatch);
                    }
                    file.write_all(&buffer[..count]).map_err(local)?;
                    done += count as u64;
                    progress.update(done);
                }
                file.sync_all().map_err(local)?;
                progress.finish(done);
                Ok(done)
            },
        )?;
        if total.is_some_and(|total| total != done) {
            return Err(FiuuuError::SizeMismatch);
        }
        Ok(done - offset)
    }
}

/// Ends an upload the way TCP needs it: say that everything was sent, then wait until the
/// server has read it and hangs up. Closing at once would reset the connection when the
/// server's session tickets are still on their way, and a slow server would lose the end of
/// the file. Reading also collects those tickets, which the next data connection has to show
/// to servers that insist on session reuse.
fn finish_upload(data: &mut Data) {
    let DataStream::Ssl(stream) = data.get_mut() else { return };
    let tls = stream.mut_ref();
    tls.conn.send_close_notify();
    while tls.conn.wants_write() {
        if tls.conn.write_tls(&mut tls.sock).is_err() {
            return;
        }
    }
    if tls.sock.shutdown(Shutdown::Write).is_err() {
        return;
    }
    while let Ok(count) = tls.conn.read_tls(&mut tls.sock) {
        if count == 0 || tls.conn.process_new_packets().is_err() {
            break;
        }
    }
}

/// `type=file;size=12;modify=20260101120000;UNIX.mode=0644; name`
fn parse_mlsd(folder: &str, line: &str) -> Option<RemoteEntry> {
    let (facts, name) = line.trim_end_matches('\r').split_once(' ')?;
    if !is_safe_name(name) {
        return None;
    }
    let mut entry = RemoteEntry {
        path: join_remote_path(folder, name).ok()?,
        name: name.to_owned(),
        is_directory: false,
        is_symlink: false,
        size: None,
        modified_at: None,
        permissions: None,
    };
    let mut typed = false;
    for fact in facts.split(';') {
        let Some((key, value)) = fact.split_once('=') else { continue };
        match key.to_ascii_lowercase().as_str() {
            "type" => {
                let kind = value.to_ascii_lowercase();
                typed = true;
                match kind.as_str() {
                    "cdir" | "pdir" => return None,
                    "dir" => entry.is_directory = true,
                    _ if kind.starts_with("os.unix=slink") || kind.starts_with("os.unix=symlink") => entry.is_symlink = true,
                    _ => {}
                }
            }
            "size" => entry.size = value.parse().ok(),
            "modify" => entry.modified_at = parse_ftp_time(value),
            "unix.mode" => entry.permissions = u32::from_str_radix(value.trim_start_matches("0o"), 8).ok().map(|mode| mode & 0o777),
            _ => {}
        }
    }
    if entry.is_directory {
        entry.size = None;
    }
    typed.then_some(entry)
}

fn parse_list(folder: &str, line: &str) -> Option<RemoteEntry> {
    let line = line.trim_end_matches('\r');
    // The parser comes from a library and works on server text, so a panic there must not spread.
    let file: ListedFile = std::panic::catch_unwind(|| {
        ListParser::parse_posix(line).or_else(|_| ListParser::parse_dos(line)).ok()
    })
    .ok()??;
    let name = file.name().to_owned();
    if !is_safe_name(&name) {
        return None;
    }
    let bits = |who: PosixPexQuery| {
        u32::from(file.can_read(who)) << 2 | u32::from(file.can_write(who)) << 1 | u32::from(file.can_execute(who))
    };
    let posix = line.starts_with(['-', 'd', 'l']);
    Some(RemoteEntry {
        path: join_remote_path(folder, &name).ok()?,
        name,
        is_directory: file.is_directory(),
        is_symlink: file.is_symlink(),
        size: (!file.is_directory()).then_some(file.size() as u64),
        modified_at: seconds(file.modified()),
        permissions: posix.then(|| bits(PosixPexQuery::Owner) << 6 | bits(PosixPexQuery::Group) << 3 | bits(PosixPexQuery::Others)),
    })
}

fn seconds(time: SystemTime) -> Option<i64> {
    time.duration_since(UNIX_EPOCH).ok().filter(|time| !time.is_zero()).map(|time| time.as_secs() as i64)
}

/// `YYYYMMDDHHMMSS` with optional fractions, always UTC.
fn parse_ftp_time(value: &str) -> Option<i64> {
    let digits = value.split('.').next()?;
    if digits.len() != 14 || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let part = |from: usize, to: usize| digits[from..to].parse::<i64>().ok();
    let (year, month, day) = (part(0, 4)?, part(4, 6)?, part(6, 8)?);
    if !(1..=12).contains(&month) || !(1..=31).contains(&day) {
        return None;
    }
    Some(days_from_civil(year, month, day) * 86_400 + part(8, 10)? * 3_600 + part(10, 12)? * 60 + part(12, 14)?)
}

fn ftp_time(seconds: i64) -> Option<String> {
    if !(0..=253_402_300_799).contains(&seconds) {
        return None;
    }
    let (days, rest) = (seconds.div_euclid(86_400), seconds.rem_euclid(86_400));
    let (year, month, day) = civil_from_days(days);
    Some(format!("{year:04}{month:02}{day:02}{:02}{:02}{:02}", rest / 3_600, rest / 60 % 60, rest % 60))
}

// Calendar conversions after Howard Hinnant, "chrono-Compatible Low-Level Date Algorithms".
fn days_from_civil(year: i64, month: i64, day: i64) -> i64 {
    let year = if month <= 2 { year - 1 } else { year };
    let era = year.div_euclid(400);
    let of_era = year.rem_euclid(400);
    let of_year = (153 * ((month + 9) % 12) + 2) / 5 + day - 1;
    era * 146_097 + of_era * 365 + of_era / 4 - of_era / 100 + of_year - 719_468
}

fn civil_from_days(days: i64) -> (i64, i64, i64) {
    let days = days + 719_468;
    let era = days.div_euclid(146_097);
    let of_era = days.rem_euclid(146_097);
    let year = (of_era - of_era / 1_460 + of_era / 36_524 - of_era / 146_096) / 365;
    let of_year = of_era - (365 * year + year / 4 - year / 100);
    let shifted = (5 * of_year + 2) / 153;
    let day = of_year - (153 * shifted + 2) / 5 + 1;
    let month = if shifted < 10 { shifted + 3 } else { shifted - 9 };
    (year + era * 400 + i64::from(month <= 2), month, day)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_machine_listings() {
        let entry = parse_mlsd("/www", "Type=file;Size=12;Modify=20260101120000.123;UNIX.mode=0644; a; b=c.txt\r").unwrap();
        assert_eq!((entry.path.as_str(), entry.size, entry.permissions), ("/www/a; b=c.txt", Some(12), Some(0o644)));
        assert_eq!(entry.modified_at, Some(1_767_268_800));
        assert!(parse_mlsd("/", "type=dir;size=4096; docs").unwrap().is_directory);
        assert!(parse_mlsd("/", "type=OS.unix=slink:/etc;size=4; link").unwrap().is_symlink);
    }

    #[test]
    fn drops_entries_that_would_leave_the_folder() {
        for line in ["type=file; ../../etc/passwd", "type=cdir; .", "type=pdir; ..", "type=file; ", "type=dir;", "", "garbage line"] {
            assert_eq!(parse_mlsd("/", line), None, "{line}");
        }
        assert_eq!(parse_list("/", "-rw-r--r-- 1 u g 3 Jan 01 2026 ../x"), None);
    }

    #[test]
    fn reads_unix_and_windows_listings() {
        let unix = parse_list("/", "drwxr-x--- 2 user group 4096 Nov 05 2025 my docs").unwrap();
        assert_eq!((unix.name.as_str(), unix.is_directory, unix.permissions), ("my docs", true, Some(0o750)));
        let windows = parse_list("/", "10-19-25  03:19PM                  403 omar.txt").unwrap();
        assert_eq!((windows.name.as_str(), windows.size, windows.permissions), ("omar.txt", Some(403), None));
    }

    #[test]
    fn survives_hostile_listing_lines() {
        // A small deterministic fuzz: mutate valid lines and cut them at every byte.
        let seeds = [
            "-rw-r--r-- 1 user group 1234 Feb 29 12:00 ż.jpg",
            "lrwxrwxrwx 1 0 0 7 Jan 01 2020 a -> b",
            "10-19-25  03:19PM       <DIR>          pub",
            "type=file;size=99999999999999999999;modify=99999999999999;UNIX.mode=9; x",
        ];
        let mut state = 0x9E37_79B9_u32;
        for seed in seeds {
            for _ in 0..20_000 {
                let mut bytes = seed.as_bytes().to_vec();
                for _ in 0..3 {
                    state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                    let index = state as usize % bytes.len();
                    bytes[index] = (state >> 16) as u8;
                }
                bytes.truncate(1 + state as usize % bytes.len());
                let line = String::from_utf8_lossy(&bytes);
                for entry in [parse_list("/a", &line), parse_mlsd("/a", &line)].into_iter().flatten() {
                    assert_eq!(remote_parent(&entry.path), "/a", "{line:?}");
                }
            }
        }
    }

    #[test]
    fn converts_times_both_ways() {
        for (seconds, text) in [(0, "19700101000000"), (951_782_400, "20000229000000"), (1_767_268_800, "20260101120000")] {
            assert_eq!(ftp_time(seconds).unwrap(), text);
            assert_eq!(parse_ftp_time(text), Some(seconds));
        }
        assert_eq!(parse_ftp_time("20261301000000"), None);
    }
}
