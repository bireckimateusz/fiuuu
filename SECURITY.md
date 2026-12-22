# Security

## What the app promises

- A password or key leaves the device only after the server has proved its identity: a trusted certificate, or a fingerprint you approved.
- A changed fingerprint blocks the connection until you decide.
- If FTPS encryption cannot be set up, the login is not sent. The app never falls back to plain FTP by itself.
- Plain FTP has to be allowed for each server separately and stays marked in red.
- A saved password belongs to one address. After a change of host, port, protocol or user it has to be entered again.
- Deleting a folder never follows links out of it.
- A device key is made in the Secure Enclave and cannot be exported.

## How it is checked

`core/tests/attacks.rs` plays hostile servers: refused and injected STARTTLS, swapped identities, commands hidden in file names, endless and broken answers. The dependencies are checked against the RustSec database on every push.

The app has not had an audit by an outside company.

## Reporting a problem

Use [private vulnerability reporting](https://github.com/bireckimateusz/fiuuu/security/advisories/new). Please do not open a public issue.
