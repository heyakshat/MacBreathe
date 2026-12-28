<p align="center">
  <a href="https://github.com/heyakshat/MacBreathe/releases/tag/v1.0.0">
    <img src="docs/assets/hero.svg" width="880" alt="MacBreathe — animated MacBook keyboard backlight breathing preview" />
  </a>
</p>

<p align="center">
  <a href="https://github.com/heyakshat/MacBreathe/releases/download/v1.0.0/MacBreathe.dmg"><img src="https://img.shields.io/badge/download-v1.0.0_.dmg-f8fafc?style=flat-square&labelColor=111418" alt="Download MacBreathe v1.0.0 DMG" /></a>
  <a href="https://github.com/heyakshat/MacBreathe/releases/tag/v1.0.0"><img src="https://img.shields.io/badge/macOS-14%2B-94a3b8?style=flat-square&labelColor=111418" alt="macOS 14+" /></a>
  <a href="https://github.com/heyakshat/MacBreathe/blob/main/MacBreathe.xcodeproj/project.pbxproj"><img src="https://img.shields.io/badge/Swift-6-f05138?style=flat-square&labelColor=111418" alt="Swift 6" /></a>
  <a href="#built-with-ai"><img src="https://img.shields.io/badge/built_with-AI-60a5fa?style=flat-square&labelColor=111418" alt="Built with AI" /></a>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="SECURITY.md">Security</a> ·
  <a href="https://github.com/heyakshat/MacBreathe/issues">Issues</a>
</p>

---

MacBook keyboards only have white LEDs. I wanted the slow breathing glow you get on gaming keyboards anyway, so I made a small menu bar app that actually dims and brightens the built-in keyboard backlight itself — no fake overlay sitting on screen.

It runs quietly in the top-right menu bar, skips the Dock, and puts your original brightness back when you stop it or quit.

## Install

Grab the latest universal build (`arm64` + `x86_64`, macOS 14+):

- **DMG:** [MacBreathe.dmg (v1.0.0)](https://github.com/heyakshat/MacBreathe/releases/download/v1.0.0/MacBreathe.dmg)
- **Checksum:** [MacBreathe.dmg.sha256](https://github.com/heyakshat/MacBreathe/releases/download/v1.0.0/MacBreathe.dmg.sha256)
- **All releases:** [GitHub Releases](https://github.com/heyakshat/MacBreathe/releases)

If you want to verify the download first:

```bash
shasum -a 256 -c MacBreathe.dmg.sha256
```

Open `MacBreathe.dmg`, drag **MacBreathe.app** into **Applications**, eject the disk image, and launch it from `/Applications` (that also keeps **Launch at login** working properly via `SMAppService`).

> First launch on another Mac: the DMG is ad-hoc signed rather than Apple notarized, so Gatekeeper will probably ask once. Right-click **Open**, or allow it under **System Settings → Privacy & Security → Open Anyway**.

## What it does

- Controls the real backlight hardware at 30 Hz on a background queue (skips writes when the change is under `0.002`)
- Lets you tune min/max brightness, speed (`0.25x`–`4.0x`), separate fade-in and fade-out durations, and pause/resume without brightness jumps
- Stays out of the Dock (`LSUIElement = true`) and remembers your last settings locally in `UserDefaults`
- Restores your previous brightness, auto-brightness setting, and idle-dim state on stop, `Quit` (`⌘Q`), `SIGTERM`, or `SIGINT`
- Pauses automatically when the Mac goes idle, sleeps, locks, turns off the display, or closes its lid (`IOPMrootDomain` / `AppleClamshellState`)
- Cancels its timer completely while paused or stopped, and stops sending UI preview updates when the menu bar popover is closed

## Breathing curves

Human eyes don't perceive LED brightness linearly — a straight ramp feels fast near the dark end and flat near the top. The default **Natural (LED)** curve applies a `1.8` gamma over a cosine ease, and you can switch to **Smooth Sine** or **Linear** from the popover.

<p align="center">
  <img src="docs/assets/curves.svg" width="880" alt="Animated comparison of Natural LED, Smooth Sine, and Linear breathing curves" />
</p>

Curve math and phase matching live in [`BreathingEasing.swift`](MacBreathe/Engine/BreathingEasing.swift).

## How it works

Apple doesn't ship a public API for keyboard backlight brightness. MacBreathe loads `/System/Library/PrivateFrameworks/CoreBrightness.framework` at runtime, checks every selector on `KeyboardBrightnessClient` with `responds(to:)` before calling it, and drives brightness with `commit: false` on animation frames so it doesn't hammer preference storage on disk.

Because App Sandbox blocks Mach IPC to `corebrightnessd`, [`MacBreathe.entitlements`](MacBreathe/App/MacBreathe.entitlements) explicitly turns the sandbox off (`com.apple.security.app-sandbox = false`). Hardened Runtime and SIP stay **on**, and it doesn't ask for root, Accessibility, or Input Monitoring permissions. Full notes and risks are in [SECURITY.md](SECURITY.md).

Worth reading if you want to audit how it works:

- [`CoreBrightnessController.swift`](MacBreathe/Hardware/CoreBrightnessController.swift) — runtime `CoreBrightness` loading and calls
- [`BreathingEngine.swift`](MacBreathe/Engine/BreathingEngine.swift) — monotonic 30 Hz timer, entry ramping, IPC throttling
- [`SystemPowerMonitor.swift`](MacBreathe/Hardware/SystemPowerMonitor.swift) — sleep/wake, lid state, and idle duration
- [`MacBreathe.entitlements`](MacBreathe/App/MacBreathe.entitlements) — entitlements (`app-sandbox = false`)
- [`build_dmg.sh`](scripts/build_dmg.sh) — Release `.app` + `.dmg` + SHA-256 packager

## Build from source

You'll need Xcode 16+ on macOS 14 or newer (tested on macOS 27.3.1 / Xcode 27.3 / Swift 6).

```bash
git clone https://github.com/heyakshat/MacBreathe.git
cd MacBreathe
open MacBreathe.xcodeproj
```

Select **MacBreathe → My Mac** and press `⌘R`. To package your own `.dmg` (and matching `.sha256` file) into `dist/`:

```bash
./scripts/build_dmg.sh
```

`dist/` is gitignored on purpose so binaries stay in [Releases](https://github.com/heyakshat/MacBreathe/releases) rather than Git history.

## Built with AI

This project was made with AI (Google Antigravity / Gemini) — code, Xcode project setup, DMG packaging, README animations, and docs were developed interactively, then compiled and verified live against a real Apple Silicon MacBook (`macOS 27.3.1`).

If you run into a bug on your Mac model or macOS version, open an issue in [GitHub Issues](https://github.com/heyakshat/MacBreathe/issues) or send a PR.

---

<p align="center">
  Made by <a href="https://github.com/heyakshat">Akshat</a> ·
  <a href="https://github.com/heyakshat/MacBreathe/releases">Releases</a> ·
  <a href="SECURITY.md">Security</a> ·
  <a href="https://github.com/heyakshat/MacBreathe/issues">Issues</a>
</p>
