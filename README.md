# Fiuuu

A file client for SFTP, FTPS and FTP on the Mac, iPhone and iPad. One purchase, no subscription, no account.

On the Mac it is laid out like FileZilla: quick connect and a log at the top, your files on the left, the server on the right, the transfer queue at the bottom. On the iPhone and iPad it also adds "Send to a server" to the share sheet.

## Help

**The app asks whether this is the right server.** Every SSH server has a key, and its fingerprint is like a face. Compare the one on screen with the one from your administrator or hosting panel. Fiuuu remembers it and warns you if it changes. Your password is sent only after you approve.

**FTPS fails with "no encryption".** The server offers only plain FTP. Ask for SFTP or FTPS. If there is no other way, choose FTP in the server details and confirm that you accept a connection anyone on the network can read.

**An agency server rejects uploads.** Fiuuu first writes to a temporary name and then renames, so nobody picks up half a photo. Some accounts are not allowed to rename. Turn on "Write directly under the final name" for that server.

**Moving from FileZilla.** In FileZilla choose File, Export and save the Site Manager entries. In Fiuuu choose Import From FileZilla. Delete the exported file afterwards, because the passwords in it are readable.

**Signing in with this device's key.** Choose "This device's key" in the server details, copy the public key and add it as a line in `~/.ssh/authorized_keys` on the server.

Found a problem? [Open an issue](https://github.com/bireckimateusz/fiuuu/issues). Please leave out addresses and passwords.

See also: [Privacy](PRIVACY.md), [Security](SECURITY.md).

## Building

You need Xcode 26, [rustup](https://rustup.rs) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

| Folder | What is in it |
| --- | --- |
| `core` | Protocols and transfers in Rust |
| `Shared` | Models, keychain, queue, sync and views used on every device |
| `Mac`, `iOS`, `ShareExtension` | The apps |
| `Tests` | Unit and interface tests, with a demo server |

`project.yml` is the source of `Fiuuu.xcodeproj`; run `xcodegen` after changing it. After changing the public part of the core, run `core/regenerate-bindings.sh`.

Core tests need Python packages from `core/tests/servers/requirements.txt`:

```sh
cd core && FIUUU_TEST_PYTHON=/path/to/venv/bin/python cargo test
```

Every push runs the core tests, vsftpd and ProFTPD, a check for known vulnerabilities, and the interface tests on simulators and a Mac.
