# Fiuuu

Fiuuu is a native iPhone and iPad file-client project. The intended App Store price is a one-time $9 purchase. It has no subscription or in-app paywall.

Open `Fiuuu.xcodeproj` in Xcode 16 or newer and run the **Fiuuu** target on iOS/iPadOS 18 or newer.

## In this build

- Four native sections: Servers, Files, Transfers, and Settings. Files is the first screen.
- Saved SFTP, FTPS, and explicitly enabled FTP server profiles. There is no five-server cap.
- Passwords stored in Keychain; server profiles do not contain passwords.
- Files imported from the Files app are copied into protected app storage and can be previewed or shared.
- Finishot's $9 lifetime referral offer is shown as pending. The app links to Finishot but does not claim that a coupon is active.
- Original Fiuuu mark, 1024-pixel app icon, and an interactive HTML layout preview in `Preview/index.html`.

## Still to implement

This project is not ready for sale yet. The remote connection engine is not wired into the app: SFTP/FTPS/FTP browsing, uploads, downloads, server-side file operations, host-key and certificate trust flows, real transfer queue controls, CloudKit profile sync, and the iOS share extension remain outstanding. The UI does not report a sample transfer as a real one.

The separate Finishot checkout is in [draft PR #1](https://github.com/bireckimateusz/finishot-web/pull/1). It stays disabled until the $9 USD one-time `FIUUU9` discount is created for the $169 lifetime product in Creem and verified in a test checkout.

`Preview/index.html` uses sample server and transfer data to show the intended layout. It is not a running client.
