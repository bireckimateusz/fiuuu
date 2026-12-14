# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Stack

SwiftUI application with a shared Rust networking core exposed through UniFFI. The active implementation in this workspace targets iPhone and iPad; the brief also calls for a universal Apple app including Mac, so the shared core and product model must not prevent a later macOS target.

## Users

- People who occasionally upload or repair files on ordinary web hosting.
- Developers and administrators who need server access from an Apple device.
- Sports photographers who send images to agency or client FTP servers.
- People who use SFTP with a home server or NAS.

## Product Purpose

Fiuuu is a native file client for browsing and transferring files with SFTP, FTPS, and explicitly enabled FTP. Success means a person can connect, move files, and return later without exposing credentials in ordinary files or sending them to an account service operated by the app owner.

## Positioning

The product combines native Apple file workflows with a security-first local credential model: no Fiuuu account, no Fiuuu storage server, and no telemetry. Network protocol code is shared in Rust while Apple-specific secrets and interface remain native.

## Operating Context

- Users connect to hosting providers, agencies, client servers, NAS devices, and other SSH/FTP servers from iPhone and iPad.
- iPhone uses one file browser pane; iPad is intended to show local and remote locations together.
- A paid App Store download costs USD $9 once in the US storefront. No subscription or in-app purchase is planned. The app is intended to be a lifetime purchase; local storefront pricing follows Apple's available price tiers.
- Sports photographers should be able to open Finishot at `https://finishot.win` from inside Fiuuu. A separate $9 discount on Finishot's $169 lifetime plan is intended for that referral. The Creem discount and checkout link are not yet provisioned; do not present a coupon as active until verified.

## Capabilities and Constraints

Confirmed for the initial product:

- SFTP, explicit FTPS, implicit FTPS, and FTP.
- Browse remote directories; upload, download, rename, delete with confirmation, create folders, and view/change permissions where supported.
- A transfer queue with concurrent transfers, progress, pause, retry, and resume where the server permits it.
- Server connection test and stored remote folders/tags.
- iOS share-sheet action to send a file to a server.
- Credentials stay in Keychain; generated SSH private keys should use Secure Enclave when the chosen SSH implementation supports an external signing callback. Secrets passed into Rust exist only for the operation and must be cleared after use.
- SFTP host keys are pinned after first trust with a SHA-256 fingerprint. A changed key blocks the connection until the user explicitly resolves it. Obsolete SSH algorithms are disabled.
- FTPS requires normal certificate validation. A self-signed certificate can be accepted only by explicit user action and then pinned. Never send credentials after failed TLS negotiation.
- FTP is opt-in per server and keeps a persistent unencrypted-connection warning visible.
- No telemetry, ads, third-party SDKs, Fiuuu account, Fiuuu server, or file-sharing links backed by an Fiuuu server.
- Distribution is through the App Store. iOS/iPadOS 18 is the minimum proposed by the brief; confirm against the final release target.
- The App Store price is paid once, so the former Free/Pro split is removed. iCloud sync is included for every purchaser, using Apple's private CloudKit database and iCloud Keychain where available; if Keychain sync is off, the app must explain that passwords need to be entered again on another device.
- v1 excludes File Provider/Finder integration, external-editor round-tripping, S3, WebDAV, SMB, scheduled sync, shortcuts, and a terminal.

Open decisions:

- Confirm the exact background-transfer behavior on the supported iOS releases; the brief makes longer background completion conditional on system support.
- Confirm the exact Creem coupon code, campaign limits, and working checkout URL before enabling the sports-photographer offer.
- The app's final name and App Store/trademark availability remain unverified; Fiuuu is the working name.

## Brand Commitments

- Fiuuu's mark and interface should complement Finishot, using its restrained monochrome identity and warm yellow accent without copying its mark.
- Finishot is the user's explicit brand reference and referral destination.
- Use Apple's native interaction patterns and SF Symbols for the iOS interface.
- Product and interface copy should be direct, specific, and free of invented security or performance claims.

## Evidence on Hand

- The user-provided product brief is recorded at `sources/` when present; synced files there are read-only.
- Finishot's connected private repository contains the brand artwork at `public/brand/finishot-icon.svg`, `finishot-mark.svg`, and `finishot-wordmark-mono.svg`.
- Finishot's current public pricing configuration sets its lifetime plan to USD $169. The separate Fiuuu $9 discount is a user decision, but no live coupon has been verified.
- The workspace contains an early SwiftUI profile-management scaffold and an HTML demonstration. Neither proves network transfers work.

## Product Principles

- Protect credentials and file contents by default.
- Make the actual connection security visible when trust or encryption changes.
- Keep file transfer usable on a phone and efficient on a larger screen.
- Prefer native Apple behavior for navigation, document access, and sharing.
- Keep the product small to operate: no user account service, analytics, ads, or unnecessary SDKs.

## Accessibility & Inclusion

Support Dynamic Type, VoiceOver labels, keyboard navigation where available, increased contrast, and both light and dark appearance using native platform controls.