# Security

## What the app promises

- A password or key leaves the device only after the server has proved its identity: a trusted certificate, or a fingerprint you approved.
- A changed fingerprint blocks the connection until you decide. A certificate you approved by hand is not replaced silently, even by one the system trusts.
- If FTPS encryption cannot be set up, the login is not sent. The app never falls back to plain FTP by itself.
- Plain FTP has to be allowed for each server separately and stays marked in red.
- A saved password belongs to one address. After a change of host, port, protocol or user it has to be entered again.
- Deleting a folder never follows links out of it. Over FTP the app relies on the listing to show links, so it compares two kinds of listing and refuses to delete when they disagree.
- A download stops when it exceeds the size the server announced. If the server announces no size, there is no such limit.
- With the app lock on, turning it off takes Face ID, Touch ID or the device passcode.
- A device key is made in the Secure Enclave and cannot be exported.

## How it is checked

`core/tests/attacks.rs` plays hostile servers: refused and injected STARTTLS, swapped identities, commands hidden in paths and logins, understated sizes, endless listings and broken answers. `core/tests/transfers.rs` does the same file work against each kind of server, links included, and the checks repeat interrupted uploads on a busy machine. The dependencies are checked against the RustSec database with every change.

The app has not had an audit by an outside company.

## Reporting a problem

Use [private vulnerability reporting](https://github.com/bireckimateusz/fiuuu/security/advisories/new). Please do not open a public issue.
