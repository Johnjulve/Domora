# Domora — Personal Life OS

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](https://www.gnu.org/licenses/gpl-3.0)
[![Version](https://img.shields.io/badge/Version-0.1.0--alpha.17-emerald.svg)](CHANGELOG.md)
[![Automated Tests](https://img.shields.io/badge/Tests-Flutter-blue.svg)](test/)
[![Aesthetic](https://img.shields.io/badge/Design-Sanctuary%20Archival-1E4B38.svg)](docs/design/Design/domora_design.md)

> **Know what you have, what needs attention, what it costs, and what you need to do next.**

Domora is an offline-first, local-ownership personal and household management platform built with **Flutter**. It unifies everyday possessions, schedules, expenses, documents, utilities, and responsibilities into one structured, relational sanctuary.

---

## What's new in 0.1.0-alpha.17

- Open **Financial Analytics** to compare spending across periods. For multiple currencies, choose **By date** to see separate totals. Category totals and trend charts require a single currency.
- Open **Transaction History** from Life Records, select a preset or custom date range, and check daily totals for each currency.
- Use **Log Again** on a repeated expense and edit individual entries in **Log History**.
- Choose how early recurring bills and subscriptions appear in **Tasks**. The default is five days before the due date. Paying a bill completes its linked task.

Alpha 17 upgrades local storage to Drift schema **v12**. Save an encrypted backup before upgrading. Opening an upgraded database with Alpha 16 is unverified.

### Previous release (0.1.0-alpha.16)

- **Recently Deleted / Trash** lets you review, restore (with odometer, bill-link, and reminder reconciliation), or permanently delete soft-deleted assets, tasks, bills, expenses, and documents from **Settings → Storage → Recently Deleted**.
- **Google Drive backups** now rotate your previous encrypted snapshot (`domora_vault_backup_v1.prev.enc.json`) before overwriting the latest snapshot, and backup export/restore uses workspace-scoped SQL subqueries with no record-count bind limit.
- **Vault missing-file UX** flags documents whose local files aren't on the current device (`FILE MISSING`) and lets you re-attach a replacement file atomically.
- **Security & updater hardening** adds strict HTTPS + GitHub host pinning and validated redirect handling in `AppUpdateService`, serialized atomic `AppPreferences` writes with fail-closed app lock on corrupt prefs, and full `/vault`, `/domora_updates`, and notification cleanup on factory erase.
- **Financial & cross-entity guardrails** group expense, unpaid bill, Today spend, and asset Total Ownership Cost totals strictly by currency (`GROUP BY currency_code`), migrate `Tasks` to Drift schema **v11** (`taskKind`), enforce active same-workspace link & numeric bounds across repositories, sync pending `Next PMS` tasks on vehicle edit, roll back vehicle odometers & bill cycles on linked expense deletes, wire recurring task completion (`daily`–`yearly`) and OS due reminders, and tighten `analysis_options.yaml` lints while modularizing `records_screen.dart`.

## Save and restore a local backup

Choose **Export Vault → Save encrypted backup** and keep the `.domora` extension if you rename the file.

In **Restore Vault**, choose **Open .domora backup**, enter the recovery words used at export, and validate the archive. Review the counts and whether existing records will be replaced before confirming. For older backups, choose **Import legacy JSON** and paste the original text. Only import plaintext from a trusted source. Anyone with the file and recovery words can decrypt the records.

## 🌟 Core Pillars

1. **Capture Once, Reuse Everywhere**: An invoice or receipt connects to an asset, maintenance record, and expense without duplicate entry.
2. **Offline-First by Default**: 100% on-device SQLite database with zero telemetric tracking, local AES encryption, and BIP-39 recovery keys.
3. **Structured Yet Extensible**: Strongly typed core entities (assets, tasks, bills, expenses) with user-defined custom categories, tags, and field definitions.
4. **Hardware Enclave Security & App Lock**: Hardware-backed biometric authentication (Face ID / Fingerprint) paired with offstage navigator masking to conceal sensitive records on app backgrounding.
5. **Zero-Knowledge Cloud Redundancy**: Optional backup to Google Drive sandboxed strictly to Domora's private application folder (`drive.appdata`), isolated from personal files.
6. **Sanctuary Archival Design Engine**: Minimalist tactile stationery aesthetic with dual light parchment and dark woodland-slate palettes calibrated for **8.9:1 WCAG AAA** contrast.
7. **Emergency Household Dossier**: 1-tap compilation and markdown clipboard export of critical property, vehicle, utility, and legal deed records for family or executors.

---

## 🏗 Architecture & Tech Stack

- **Framework**: [Flutter](https://flutter.dev) (Dart 3.x) — mobile-first (Android target)
- **Local Persistence**: SQLite via [Drift](https://drift.simonbinder.eu/) (strongly-typed DAOs, transactions, and schema migrations through v12)
- **State Management**: [Riverpod 3.x](https://riverpod.dev/) (reactive `StreamProvider` bindings)
- **Navigation**: [GoRouter](https://pub.dev/packages/go_router) with offstage route concealing
- **Hardware Enclave Security**: [`local_auth`](https://pub.dev/packages/local_auth) running on `FlutterFragmentActivity` with `FLAG_SECURE`, Android `allowBackup="false"` / `dataExtractionRules` D2D protection, PBKDF2-hashed 6-digit Fallback PIN, persistent lockout, and [`flutter_secure_storage`](https://pub.dev/packages/flutter_secure_storage) OS Keystore/Keychain storage
- **Zero-Knowledge Backup Cryptography**: [`cryptography`](https://pub.dev/packages/cryptography) (AES-256-GCM + 100k-iteration PBKDF2-HMAC-SHA256) and [`bip39_mnemonic`](https://pub.dev/packages/bip39_mnemonic) 12-word recovery keys
- **Cloud Redundancy**: [`google_sign_in`](https://pub.dev/packages/google_sign_in) & [`google_sign_in_web`](https://pub.dev/packages/google_sign_in_web) with restricted `drive.appdata` REST v3 encrypted workspace snapshot upload & restore (Vault binary attachments stay on-device)
- **Local Reminders**: [`flutter_local_notifications`](https://pub.dev/packages/flutter_local_notifications) with Android boot/schedule receivers, lazy Android 13+ permission requests, and automatic exact-to-inexact alarm fallback
- **In-App Updates**: Unified GitHub Releases updater (`AppUpdateService`) with SemVer/prerelease matching, streamed Android APK download & installer launch (`open_filex`), plus browser `View Release` and `Copy Link` fallbacks

---

## 📁 Project Structure

```text
lib/
├── core/             # Shared contracts, database, design tokens, background services
│   ├── database/     # Drift SQLite tables, DAOs, and v1-v12 migrations
│   ├── services/     # Biometric, GoogleAuth, Notification, and Backup services
│   └── theme/        # Sanctuary Archival light & dark themes, typography, tokens
├── features/         # Modular feature slices
│   ├── assets/       # Vehicles, properties, appliances, and PMS limits
│   ├── bills/        # Recurring utilities, due dates, and payment status
│   ├── dashboard/    # Reactive today metrics, focus tasks, and life binders
│   ├── documents/    # Vault file attachments, warranties, and receipts
│   ├── expenses/     # Financial minor-unit ledger & multi-linked expenses
│   ├── onboarding/   # 5-step sanctuary carousel & mandatory legal consent gate
│   ├── records/      # Universal records, custom attributes, and categories
│   ├── reminders/    # Task alarms and domestic cadence digests
│   ├── security/     # AppLockScreen and biometric hardware barriers
│   ├── settings/     # Emergency dossier, Google Drive sync, and updates
│   └── tasks/        # Cadence routines, snooze modal, and completion logs
└── main.dart         # Entrypoint, theme mode provider, and lock observer
```

---

## 🚀 Getting Started

### Prerequisites
- [Flutter SDK](https://flutter.dev/docs/get-started/install) (>= 3.22.0)
- Dart SDK (>= 3.12.0)
- Android Studio or Xcode (for mobile emulator / physical device execution)

### Installation
```bash
# Clone the repository
git clone https://github.com/Johnjulve/Domora.git
cd Domora

# Install dependencies
flutter pub get

# Run the test suite
flutter test

# Run on connected device or emulator
flutter run
```

---

## 📖 Documentation
- [Sanctuary Archival Design System & Flow Curves](docs/design/Design/domora_design.md)
- [Project Changelog](CHANGELOG.md)

---

## 📄 License

This project is licensed under the **GNU General Public License v3.0** (GPL-3.0). See the [LICENSE](LICENSE) file for details.

Copyright (c) 2026 John Andrei Julve.
