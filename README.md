<div align="center">

# KeyCase

**A local-first password manager and TOTP authenticator for Android.**

No account. No cloud. No telemetry. One encrypted vault on your device.

[![CI](https://github.com/LumiDesk/keycase/actions/workflows/ci.yaml/badge.svg?branch=main)](https://github.com/LumiDesk/keycase/actions/workflows/ci.yaml)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-Android-3DDC84?logo=android&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-3.47.2-02569B?logo=flutter&logoColor=white)
![No cloud](https://img.shields.io/badge/cloud-none-12B8A6)
![No telemetry](https://img.shields.io/badge/telemetry-none-12B8A6)

</div>

KeyCase stores logins, notes, and TOTP/HOTP/Steam codes in a single
`AES-256-GCM` container. A key derived from the master password with `Argon2id`
wraps a random 256-bit vault key, and the container is the only place where
entry data ever exists on disk. The app has no account system, no sync, and no
analytics; the only network request is the optional update check you trigger
from **Settings → About**.

## Screenshots

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/home-light.png" width="220" alt="Home, light" /><br /><sub>Home</sub></td>
    <td align="center"><img src="docs/screenshots/logins-dark.png" width="220" alt="Logins, dark" /><br /><sub>Logins</sub></td>
    <td align="center"><img src="docs/screenshots/tokens-dark.png" width="220" alt="Tokens, dark" /><br /><sub>Tokens</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/detail-dark.png" width="220" alt="Token detail, dark" /><br /><sub>Token detail</sub></td>
    <td align="center"><img src="docs/screenshots/editor-dark.png" width="220" alt="Editor, dark" /><br /><sub>Editor</sub></td>
    <td align="center"><img src="docs/screenshots/settings-dark.png" width="220" alt="Settings, dark" /><br /><sub>Settings</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/icon-library.png" width="220" alt="Icon library, dark" /><br /><sub>Icon library</sub></td>
    <td align="center"><img src="docs/screenshots/icon-picker.png" width="220" alt="Icon picker, dark" /><br /><sub>Icon picker</sub></td>
    <td align="center"><img src="docs/screenshots/token-add-menu.png" width="220" alt="Add token menu, dark" /><br /><sub>Add token</sub></td>
  </tr>
</table>

## Features

| Area | What you get |
|---|---|
| **Vault** | Create with a master password, unlock, lock now, auto-lock when leaving the app; unlocking returns to the page you were on |
| **Security** | Argon2id key derivation, AES-256-GCM, `FLAG_SECURE` on by default, biometric unlock via Android Keystore, clipboard auto-clear |
| **Logins** | Account, password, multiple URLs, notes, random password generator, copy to clipboard |
| **Tokens** | TOTP, HOTP (with counter), Steam; JetBrains Mono code characters; add by QR scan or manually (scanned data opens in the editor for review); one shared ticker, per-row countdown ring, next-code preview, configurable code-switch animation; optional notes |
| **Lists** | A–Z grouping, search across names/accounts/URLs/notes, favorites, three sort orders |
| **Icons** | Three bundled SVG packs (6,800+ logos: badge, full-color, mono), automatic brand matching, searchable picker, browse-only library in Settings, custom image icons |
| **Imports** | Aegis JSON exports (plain or password-encrypted), Google Authenticator migration links, KeyCase backups |
| **Backups** | Encrypted `.kcbak` export/import; up to 10 automatic snapshots in a SAF folder you choose |
| **Cleanup** | Trash with restore and purge, security center for weak/reused/stale passwords |
| **Appearance** | System/light/dark, five accent presets, custom HSV color, Chinese/English |
| **Settings** | Category pages for appearance, security, tokens, data and backup, and about |
| **Updates** | Manual "check for updates" against GitHub Releases; no background polling |

## Tech stack

| Layer | Choice |
|---|---|
| UI | Flutter 3.47.2, Material 3, Android system UI font, a JetBrains Mono subset for verification codes, project design tokens (`kc*` colors, radii, `KcPage` / `KcCard` / `KcHeader`) |
| State | `ChangeNotifier` + `InheritedNotifier`; no Provider/Riverpod/Bloc |
| Vault format | Single `KCV1` file; payload `schemaVersion 2`: gzip JSON with mutually exclusive `login` / `totp` objects, `AES-256-GCM`, 16-byte tag |
| Key derivation | `Argon2id` (64 MiB, 3 iterations, p=2) via `cryptography`; parameters stored in the container header |
| Native bridge | One `MethodChannel`: `FLAG_SECURE`, Android Keystore-wrapped vault key, SAF backup folder I/O |
| Biometrics | `local_auth` / `BiometricPrompt` with master-password fallback |
| QR scanning | `mobile_scanner` |
| Icons | `flutter_svg` + three bundled SVG packs (Simple Icons, dashboard-icons, aegis-icons) |
| Preferences | `shared_preferences` (UI topics only; never vault data) |
| Backup I/O | Native Storage Access Framework bridge (`.kcbak`), including bounded stream import |
| CI/CD | GitHub Actions, Flutter 3.47.2, signed `arm64` release APK |

## Architecture

```text
lib/
├── main.dart                    app entry, controller bootstrap, root routing
├── app/
│   ├── keycase_controller*.dart  single source of truth (ChangeNotifier)
│   ├── keycase_scope.dart        InheritedNotifier injection
│   ├── keycase_state.dart        UI state, error/notice codes
│   ├── vault/                    KCV1 container, repository, backups, queries
│   ├── crypto/                   Argon2id, AES-GCM, Base32, secure random
│   ├── otp/                      TOTP/HOTP/Steam and the app-wide clock
│   ├── import/                   otpauth, Aegis, Google migration
│   ├── icons/                    three bundled icon packs and SVG rendering
│   ├── security/                 weak/reused/stale password audit
│   ├── platform/                 native bridge and biometrics
│   ├── models/                   domain models and JSON mapping
│   ├── data/                     device preferences
│   ├── update/                   optional GitHub release check
│   ├── util/                     date, URL, and password helpers
│   ├── logging/                  AppLogger
│   ├── app_theme.dart            design tokens and ThemeData
│   └── app_typography.dart       UI/code fonts, weights, license registration
├── pages/                        screens; shared modal helpers live in sheets.dart
├── common_widgets.dart           shared widgets (parts under app/)
└── l10n/                         Chinese/English ARB files and generated code
android/                          Flutter host and the single native bridge
assets/iconpacks/                 three bundled icon packs (SVG + pack.json + LICENSE)
assets/fonts/                     JetBrains Mono code-font subset and its license
docs/                             design system, components, architecture, decisions
```

**Data flow**

1. `KeyCaseController.bootstrap()` reads preferences and checks for `vault.kcv`.
2. `VaultRepository` derives and verifies keys in a background isolate, then
   returns an in-memory `UnlockedVault`.
3. UI actions call controller methods; the controller builds the next
   `VaultData`, `VaultRepository.save()` serializes writes, and the container is
   replaced atomically (temp file + rename).
4. Locking clears the vault key and the decrypted data; the unlock screen covers the
   current page until you unlock again, then returns you to it. The file stays encrypted.

## Security model

- **Encrypted at rest.** Entries only exist inside the `KCV1` container. The
  `schemaVersion 2` payload is gzip-compressed JSON with mutually exclusive login/token
  objects, encrypted with a random 256-bit vault key;
  the vault key is wrapped by a password key derived with Argon2id. The vault id
  is bound as AAD.
- **No plaintext on disk.** Master password, vault key, TOTP secrets, and entry
  contents are never written to logs, preferences, caches, or temporary files.
- **Clipboard.** Copied passwords and codes are cleared after 60 seconds when the clipboard
  still contains the value KeyCase wrote. This can be disabled in Settings.
- **Biometric unlock.** The vault key is encrypted by a non-exportable Android
  Keystore key and stored in app-private preferences. The system BiometricPrompt
  gates every unlock; the master password remains the fallback.
- **Password change.** Changing the master password rotates the vault key and
  re-encrypts the payload; the old password cannot decrypt future data even with
  an older backup. Biometric unlock is disabled and must be enrolled again.
- **No cloud backup.** `allowBackup="false"` keeps Android from copying the
  vault. Backups are encrypted container copies, exported through the system
  document picker.
- **No telemetry.** The only network call is a user-triggered request to
  `api.github.com` for the latest release. Nothing is uploaded.
- **No recovery.** A forgotten master password cannot be recovered; export a
  backup first. See [SECURITY.md](SECURITY.md) for the threat model.

## Build

Requirements: Flutter 3.47.2, Java 17, Android SDK (API 26+).

```bash
flutter pub get
flutter run -d emulator-5554
flutter build apk --debug
flutter build apk --release    # signed with signing/keycase-release.jks
```

Run the CI checks locally:

```bash
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
flutter build apk --debug
```

For local UI checks, seed a demo vault and auto-unlock it:

```bash
flutter run -d emulator-5554 --dart-define=SEED_DEMO=true
```

The demo build also turns off screenshot protection, so `adb shell screencap` captures real
frames instead of a black screen.

## Release

Releases are built by GitHub Actions from a `vX.Y.Z` tag:

```bash
dart run scripts/publish.dart patch   # or minor / major
```

The script bumps `pubspec.yaml` and `lib/app/app_version.dart`, runs
format/analyze/test, merges its release PR with a merge commit, then tags the
release commit and pushes the tag. CI builds a signed `arm64` APK and creates a
**prerelease**: the title is `KeyCase X.Y.Z` and the body comes from
`docs/release-notes/vX.Y.Z.md`. Promote it to latest after installing and
verifying it on a device. The full process is in
[docs/dev/release.md](docs/dev/release.md).

## Project status

Current release: **1.2.4**.

Only Android is supported. The vault payload is `schemaVersion 2`. The
`android/` directory is the sole delivery target;
there is no web or desktop build. See [CHANGELOG.md](CHANGELOG.md) for user-visible changes.

## Documentation

- [AGENTS.md](AGENTS.md) — working rules, layout, and documentation sync policy
- [docs/design/design-system.md](docs/design/design-system.md) — colors, type, surfaces
- [docs/design/components.md](docs/design/components.md) — component and helper registry
- [docs/dev/architecture.md](docs/dev/architecture.md) — source navigation
- [docs/dev/testing.md](docs/dev/testing.md) — test layers and emulator checklist
- [docs/dev/tech-decisions.md](docs/dev/tech-decisions.md) — crypto, Keystore, format, backups
- [docs/dev/release.md](docs/dev/release.md) — versioning, release notes, promotion
- [SECURITY.md](SECURITY.md) — threat model and reporting

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
