# MacBreathe

A native macOS menu bar app (Swift 6, SwiftUI, Xcode) that creates a smooth breathing animation using your MacBook's built-in white keyboard backlight.

## Features

- **Real hardware backlight control** via dynamic `CoreBrightness` (`KeyboardBrightnessClient`) — no fake in-app visual overlay
- **Smooth breathing engine** running at 30 Hz on a dedicated serial queue with `Natural (LED)` gamma-compensated sine, `Smooth Sine`, and `Linear` curves
- **Customizable** min/max brightness, speed multiplier (`0.25x`–`4.0x`), independent fade-in/fade-out durations, and pause/resume without brightness jumps
- **Menu-bar-only app** (`LSUIElement = true`, no Dock icon) with optional Launch at Login (`SMAppService.mainApp`)
- **Smart controls**: persists settings in `UserDefaults`, restores original brightness/auto-brightness/idle-dim state on stop and exit, pauses when idle, handles sleep/wake/display sleep/session lock, and reacts to lid close/open via IOKit (`IOPMrootDomain` `AppleClamshellState`)
- **Minimal overhead**: cancels its timer completely when paused/stopped and suppresses UI preview updates when the popover is closed

## Repository Structure

```text
.
├── .github/workflows/ci.yml      # Read-only CI build verification
├── .gitattributes                # Line-ending and binary rules
├── .gitignore                    # Excludes binaries, DMGs, secrets, xcuserdata
├── README.md
├── SECURITY.md                   # Security model, sandbox rationale, audit guide
├── MacBreathe.xcodeproj/         # Xcode project + shared scheme (no xcuserdata)
├── MacBreathe/
│   ├── App/                      # Entry point, coordinator, Info.plist, entitlements
│   ├── Assets.xcassets/          # App icon and asset catalog
│   ├── Engine/                   # Breathing curve math and timer engine
│   ├── Hardware/                 # Backlight protocol, CoreBrightness, power/lid/idle
│   ├── Settings/                 # Model, UserDefaults manager, Launch at Login
│   └── UI/                       # Menu bar popover, live readout bar, status badge
└── scripts/
    └── build_dmg.sh              # Builds Release .app, packages DMG, writes SHA-256
```

## Requirements

- MacBook with a built-in backlit keyboard (macOS 14.0+ Sonoma or later; verified on macOS 27.3.1 arm64)
- Xcode 16+ (verified with Xcode 27.3 / Swift 6)

## Build & Run in Xcode

1. Open `MacBreathe.xcodeproj` in Xcode.
2. Select **MacBreathe** -> **My Mac**.
3. Confirm **App Sandbox** is disabled under **Signing & Capabilities** (see [SECURITY.md](SECURITY.md) for why).
4. Press `⌘R` to build and run. Look for the keyboard icon in the top-right menu bar.

## Build a Distributable `.dmg`

```bash
./scripts/build_dmg.sh
```

This creates:
- `dist/MacBreathe.dmg` (compressed universal `arm64` + `x86_64` Release image with `MacBreathe.app` and an `/Applications` shortcut)
- `dist/MacBreathe.dmg.sha256` (SHA-256 checksum for release verification)

> **Note:** `dist/` is gitignored on purpose. Attach `MacBreathe.dmg` and `MacBreathe.dmg.sha256` to a GitHub Release instead of committing binaries into Git history.

## Verification

Verify a downloaded DMG before opening it:

```bash
shasum -a 256 -c MacBreathe.dmg.sha256
```

## Security & Compatibility

See [SECURITY.md](SECURITY.md) for details on why `CoreBrightness.framework` is loaded dynamically, why App Sandbox must stay off, and how Hardened Runtime and SIP remain enabled. Because this build uses a private Apple framework, it cannot be distributed on the Mac App Store.
