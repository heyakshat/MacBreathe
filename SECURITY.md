# Security Policy & Architecture Notes

## Security Guarantees

MacBreathe is designed to run with minimal privileges and zero system modifications:

- **SIP stays enabled:** Does not require disabling System Integrity Protection.
- **No root / `sudo`:** Runs entirely in user space as a standard macOS app.
- **No kernel extensions or drivers:** No kexts, DriverKit extensions, or helper daemons.
- **Hardened Runtime enabled:** Built with `ENABLE_HARDENED_RUNTIME = YES` (`-o runtime`).
- **No Accessibility / Input Monitoring permissions:** Idle time is read via `CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: kCGAnyInputEventType)`, which requires no sensitive TCC grants.
- **No network access:** MacBreathe makes zero outbound network requests and collects no telemetry.
- **Local persistence only:** User preferences are stored locally in `UserDefaults` under `com.macbreathe.settings.v1`.

## Why App Sandbox Is Disabled

Apple does not provide a public API for controlling MacBook keyboard backlight brightness. MacBreathe dynamically loads `/System/Library/PrivateFrameworks/CoreBrightness.framework` and calls `KeyboardBrightnessClient`, which communicates over Mach IPC with `corebrightnessd`.

- With App Sandbox enabled, macOS blocks Mach IPC to `corebrightnessd` (`copyKeyboardBacklightIDs` returns `nil`).
- Therefore `MacBreathe/App/MacBreathe.entitlements` explicitly sets:
  ```xml
  <key>com.apple.security.app-sandbox</key>
  <false/>
  ```
- Because it uses a private framework and runs unsandboxed, MacBreathe is intended for **personal/direct builds only**, not Mac App Store distribution.

## Private API Risk & Defensive Design

- Private symbols are **never statically linked**. `CoreBrightnessController` loads `CoreBrightness.framework` at runtime via `Bundle(path:)`, looks up `KeyboardBrightnessClient` via `NSClassFromString`, and verifies every selector with `responds(to:)` before invoking it.
- If Apple changes or removes a selector in a future macOS release, MacBreathe disables controls gracefully and shows an availability error instead of crashing.
- Clean exit (`Quit`, `⌘Q`, `SIGTERM`, `SIGINT`) stops the animation timer synchronously and restores original brightness, auto-brightness, and idle-dimming state. An uncatchable `SIGKILL` cannot run cleanup code.

## Binary Distribution & Verification

Compiled `.dmg` and `.app` binaries are intentionally **excluded from Git history** (see `.gitignore`) to prevent repo bloat and untrusted-binary drift. Distribute binaries via **GitHub Releases** alongside their SHA-256 checksum:

```bash
shasum -a 256 -c MacBreathe.dmg.sha256
```

Locally built DMGs are ad-hoc signed (`Sign to Run Locally`, which causes Xcode to add `com.apple.security.get-task-allow = true`). For sharing across Macs without Gatekeeper warnings, sign with a **Developer ID Application** certificate and notarize with `xcrun notarytool` + `xcrun stapler`.

## Files to Audit First

- `MacBreathe/App/MacBreathe.entitlements` — app entitlements
- `MacBreathe/App/Info.plist` — bundle metadata (`LSUIElement = true`)
- `MacBreathe/Hardware/CoreBrightnessController.swift` — all private `CoreBrightness` calls
- `MacBreathe/Hardware/SystemPowerMonitor.swift` — power/lid/idle observers
- `scripts/build_dmg.sh` — Release build and DMG packaging script

## Reporting a Vulnerability

If you find a security issue, avoid posting exploit details publicly. Open a private security advisory on the repository (GitHub **Security → Advisories → Report a vulnerability**) or contact the repository maintainer directly.
