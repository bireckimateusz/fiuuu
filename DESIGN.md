# Fiuuu design system

Fiuuu is a companion brand to Finishot. It shares Finishot's restraint, strong contrast, and warm amber, while using its own file-route mark and native Apple components. The Finishot artwork is a reference for the family resemblance, not an asset to copy.

## Use scene

The user checks a server or sends a file from an iPhone in a bright venue, on a train, or at a desk. On iPad, the app may remain open beside a photo editor or Files. Follow the system appearance so the screen remains legible across those settings.

## Color

- Near-black ink: `#1F1F1F` for the brand mark and strong emphasis.
- Warm paper: `#FAFAF9` as the light appearance reference; use semantic system backgrounds and grouped surfaces in the actual app.
- Amber: `#F5B83D` for selection and transfer progress. Use dark text on amber; never use amber text on a light background.
- Use semantic system red and green with explicit text for security warnings and verified states. Never make security state color-only.
- Dark appearance receives its own contrast-checked amber and semantic surfaces; do not force the light palette over Dark Mode.

## Type and controls

- SF system type throughout the operating interface, with Dynamic Type and a 17-point body baseline.
- Use standard SwiftUI navigation bars, `NavigationStack`, `NavigationSplitView`, grouped lists, sheets, alerts, buttons, and SF Symbols.
- Maintain 44-point minimum touch targets and visible VoiceOver labels.
- Tabs are sections: Serwery, Pliki, Transfery, Ustawienia. The first launch opens Pliki. iPhone uses one file pane; iPad places local and remote panes side by side.

## Signature

Keep the active transfer visible at the bottom of the file work area, with the file, destination, progress, and a direct pause or retry action. Keep server identity and trust state together above the current path. These states belong in the content hierarchy; they are not decorative badges.

## Mark

Create a distinct Fiuuu “F” route mark in near-white and amber on Finishot's near-black rounded-square field. A short amber arrow exits the open middle stroke to signal file movement. Do not reuse Finishot's central “i” mark or wordmark. Keep geometry crisp and simple enough for a 60-point tab icon and a 1024-pixel App Store icon.

## States and motion

- Follow the system's light/dark appearance, increased contrast, Reduce Motion, and Dynamic Type.
- Preserve system navigation and sheet transitions. Use motion only to explain a file transfer's actual progress or a state change.
- FTP always carries a written unencrypted warning and persistent red status. SFTP host-key changes and untrusted FTPS certificates block the connection until the user resolves the trust decision.

## Content

Name actions directly. Errors state what failed and how to recover. Do not claim a transfer, trust state, or discount is active until the underlying operation or Creem checkout confirms it.
