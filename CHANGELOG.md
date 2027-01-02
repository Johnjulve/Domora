# Changelog

All notable changes to the Domora project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0-alpha.17] - 2027-01-02

### Added
- Financial Analytics with date filters, period comparisons, spending breakdowns by category or date, and single-currency trend charts.
- Preset and custom date ranges in Transaction History, daily totals by currency, and shortcuts from Life Records.
- Configurable due tasks for recurring bills and subscriptions. Paying a bill completes its linked task. Pausing, cancelling or disabling reminders clears the pending task.
- **Log Again** and editable **Log History** for repeated expenses.

### Changed
- Life Records groups repeated standalone expenses and simplifies category labels.
- Updated Today, task lists, record details, expense and maintenance forms, bill creation, confirmation dialogs and the Document Vault library and sheets.
- Drift schema v12 adds bill reminder preferences and a link from tasks to bills. Backups preserve these fields. Older backups without them default to reminders enabled five days in advance and no task link.

### Fixed
- Financial Analytics hides the category chart and cards when a period contains multiple currencies. **By date** keeps totals separate for each currency.
- When bill processing runs after the due date, existing low- or medium-priority due tasks move to high priority without creating duplicates.

## [0.1.0-alpha.16] - 2026-12-29

### Added
- **Recently Deleted / Trash Screen (`TrashScreen`, `RecordRepository`)**:
  - Added `watchDeletedRecordsByWorkspace`, transactional `restoreRecord` (reconciling active vehicle odometers monotonically and active one-time/recurring bill payment links), `permanentlyDeleteRecord` (strictly refusing active records), and workspace-scoped `emptyTrash`.
  - Built a dedicated Sanctuary Archival `TrashScreen` accessible from `Settings → Storage → Recently Deleted` with live item counts, type filter chips, unmount-safe Restore (rescheduling pending task reminders), Delete Forever, Empty Trash, and canonicalized symlink-safe `deleteOwnedVaultFiles` containment inside Domora's `vault/` directory.
- **Google Drive Backup Snapshot Rotation (`GoogleDriveBackupService`)**:
  - Preserved `domora_vault_backup_v1.enc.json` (`current`) and added safe rotation of existing raw encrypted bytes (without decrypting) into `domora_vault_backup_v1.prev.enc.json` (`previous`) before overwriting, plus `getPreviousBackupMetadata` and `restoreFromCloud(..., usePrevious: true)`.
- **Vault Missing-File UX & Atomic Re-attach (`VaultScreen`, `DocumentRepository`)**:
  - Added async `localFileExistsProvider` (`autoDispose`, propagating real I/O errors as `AsyncError`) to distinguish metadata-only documents from missing on-device attachments, surfacing `FILE MISSING` card badges, a missing-file banner, and atomic `updateDocumentFileAttachment` re-attach with shared vault copy/MIME helpers.
- **Drift Schema v11 — Typed `Tasks.taskKind` (`AppDatabase`, `TaskItem`, `BackupRepositoryImpl`)**:
  - Added nullable `Tasks.taskKind` (`'pms'` for auto-scheduled vehicle PMS reminders) with automatic `v10 → v11` migration backfill and pre-`v11` JSON backup restore backfill, replacing fragile `Next PMS%` title-prefix checks across repositories and UI guards.
- **Lifecycle Consistency & Task Due Reminders (`RecordRepositoryImpl`, `TaskRepositoryImpl`, `task_reminder_helper.dart`)**:
  - Added `cancelLinkedPendingTasks` / `pauseLinkedAutoLogBills` soft-delete guardrails to `RecordRepository.softDeleteRecord` and default-checked confirmation options in `AssetDetailSheet`.
  - Synced active pending `Next PMS` task `dueDate` and default titles atomically when vehicle PMS targets change in `EditAssetSheet` (preserving custom user-renamed titles and snoozed dates on distance-only vehicles).
  - Implemented calendar-safe `TaskItem.advanceRecurrenceDate` (`daily`, `weekly`, `monthly`, `quarterly`, `semi_annual`, `yearly` with month-end/leap-day clamping) and idempotent next-occurrence spawning on recurring task completion.
  - Added `NotificationService.taskReminderNotificationId` (deterministic JS-safe 32-bit FNV-1a) and wired task due reminder scheduling/rescheduling/cancellation across create, snooze, complete, reopen, and delete flows, plus pre-completion maintenance prompts for `Next PMS` tasks.

### Changed
- **Incremental UI Modularization & Stricter Lints (`records_screen.dart`, `analysis_options.yaml`)**:
  - Extracted `AddAssetSheet` (`add_asset_sheet.dart`) and `AssetDetailSheet` (`asset_detail_sheet.dart`) out of `records_screen.dart` (reducing it from 3,648 → 1,121 lines, `-69.3%`) with backward-compatible re-exports.
  - Enabled 9 curated reliability lint rules in `analysis_options.yaml` (`always_declare_return_types`, `cancel_subscriptions`, `close_sinks`, `literal_only_boolean_expressions`, `no_adjacent_strings_in_list`, `prefer_const_declarations`, `test_types_in_equals`, `throw_in_finally`, `unnecessary_statements`) and ignored local `devtools_options.yaml` in `.gitignore`.
- **Backup Subquery Scaling (`BackupRepositoryImpl`)**:
  - Replaced `isIn(recordIds)` with workspace-scoped Drift subqueries (`isInQuery`) across export and `clearExisting` restore to eliminate SQLite bind-parameter limits on large households.

### Fixed
- **Security Hardening (`AppUpdateService`, `AppPreferences`, `app_lock_provider.dart`, `SettingsProfileScreen`)**:
  - Enforced strict HTTPS + exact GitHub host allowlists (`github.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com`) and manual validated redirect handling (`followRedirects = false`, max 5 hops) in `AppUpdateService`.
  - Serialized atomic `AppPreferences` writes (`.tmp` + `flush` + `rename`), detected corrupt JSON (`isCorrupted`), extracted `appLockedProvider` (breaking the circular import with `main.dart`), and added a mirrored `SecureKeyStore` lock flag (`domora_app_lock_enabled_v1`) so both PIN and biometrics-only locks fail closed on corrupt preferences.
  - Completed `_performEraseAllData()` cleanup to cancel all scheduled notifications, delete `/vault` attachments and `/domora_updates` APKs, guard Keystore errors independently, unlock `appLockedProvider`, and invalidate workspace providers.
- **Currency-Safe Financial Aggregations (`CurrencyFormatter`, `ExpenseRepositoryImpl`, `BillRepositoryImpl`, `TodayScreen`, `AssetDetailSheet`)**:
  - Added SQL `GROUP BY currency_code` streams (`watchTotalExpensesByAssetByCurrency`, `watchTotalWorkspaceExpensesByCurrency`, `watchTotalUnpaidBillsByCurrency`) and per-currency `Total Ownership Cost` / `Total spent` formatting so differing currencies are never silently summed as PHP.
- **Cross-Entity Data Guardrails (`record_link_guard.dart`, `BillRepositoryImpl`, `ExpenseRepositoryImpl`, `TaskRepositoryImpl`)**:
  - Added bill payment history deletion (`deleteBillPaymentLog`), routed bill-linked expense deletion through it atomically, rolled back `Assets.odometerReading` when deleting the highest-mileage maintenance log, reconciled vehicle PMS targets & `expenses.linkedTaskRecordId` on direct PMS task delete, filtered soft-deleted assets from task joins, adapted Next PMS scheduling to the first maintenance log, and enforced shared active same-workspace link & numeric bounds across all 5 repositories.
- **Automated Tests**: Expanded test coverage from 413 to **567 passing tests** with **0 analyzer issues**.

## [0.1.0-alpha.15] - 2026-12-15

### Added
- **Onboarding Returning-User Restore & Optional Fallback PIN (`RestoreSourceSheet`, `CloudRestoreDialog`, `SecurityStep`)**:
  - After accepting the terms on the Welcome screen, returning users can choose a local `.domora` file, legacy JSON, or Google Drive to restore their household; Drive restore saves the verified 12-word recovery key on-device.
  - Added optional 6-digit Fallback PIN setup during onboarding (`SecurityStep`) for app unlock (encrypted backups still require the 12-word recovery key).
- **Real BIP-39 Recovery Keys & OS Keystore Storage (`RecoveryKeyService`, `SecureKeyStore`)**:
  - Replaced hardcoded recovery words across Onboarding (`RecoveryKeyStep`) and Settings (`SettingsProfileScreen`) with genuine 12-word English BIP-39 mnemonics (`bip39_mnemonic`) persisted in Android Keystore / iOS Keychain (`flutter_secure_storage`) with an injectable `InMemorySecureKeyStore` for tests.
  - Made the `Recovery Key` viewer accessible in Settings for both Google Drive-connected and offline-only users.
- **Client-Side AES-256-GCM Backup Encryption (`BackupCryptoService`)**:
  - Added authenticated AES-256-GCM encryption with 100,000-iteration PBKDF2-HMAC-SHA256 key derivation (`cryptography`), random 16-byte salts, random 12-byte nonces, and strict versioned envelope validation (`domora-encrypted-backup` v1).
  - Local exports now save encrypted `.domora` files through the system file picker. Removed the encryption switch, raw preview, and clipboard export. Failed encryption stops the export.
  - File restore requires authenticated decryption and snapshot validation before confirmation. The separate **Import legacy JSON** option accepts trusted older plaintext and encrypted archives.
- **PBKDF2 Fallback PIN Lock & Emergency Recovery Key Unlock (`PinLockService`, `PinSetupDialog`, `AppLockScreen`)**:
  - Removed the insecure 1-tap `Quick Unlock (Alpha Fallback)` bypass from `AppLockScreen` and upgraded `AppLockScreen` to adaptive Sanctuary Light/Dark theme tokens with `_LocalOverlayHost` safety inside `MaterialApp.builder`.
  - Added 6-digit Fallback PIN configuration under `PRIVACY & SECURITY` in Settings backed by atomic JSON PBKDF2-HMAC-SHA256 storage (never plaintext), constant-time verification, and persistent 5-attempt / 30-second brute-force lockout surviving app restarts.
  - Added verified 12-word Recovery Key emergency unlock fallback and `try/catch/finally` protection against keystore `PlatformException` failures.
- **Real Google Drive `drive.appdata` Encrypted Backup & Restore (`GoogleDriveBackupService`, `GoogleAuthService`)**:
  - Added OAuth2 Bearer token header acquisition (`GoogleAuthService.getAuthorizationHeaders`) with lightweight session restoration.
  - Implemented real Google Drive v3 `appDataFolder` REST sync (`POST` multipart create, `PATCH` media in-place update, `GET ?alt=media` download) encrypting workspace JSON client-side before upload and verifying decryption + SHA-256 checksums before atomic Drift restore.
  - Replaced placeholder `Back up now` in `SettingsProfileScreen` with real encrypted upload, in-flight loading guards, real formatted timestamps, honest error handling, explicit notice that Vault binary attachments stay on-device, and a new `Restore from Google Drive` modal dialog.
  - Centralized post-restore Riverpod invalidation in `invalidateWorkspaceProviders(WidgetRef ref)` across all 24 workspace/feature providers.
- **In-App Android APK Updater & Reliable Release Fallbacks (`AppUpdateService`, `SettingsProfileScreen`, `SettingsSheet`)**:
  - Added unified `AppUpdateService` with full SemVer + prerelease tier ordering (`alpha < beta < rc < stable`, preserving `+build` metadata), `/releases/latest` + `/releases?per_page=10` draft-filtered pre-release discovery, and separate `htmlUrl` vs `.apk` asset preservation.
  - Added streamed in-app APK downloading (`<cache>/domora_updates/`) with total deadline timeout, ZIP/APK `PK` magic-byte & `contentLength` validation, temp cleanup on failure, and Android package installer handoff via `open_filex` (`application/vnd.android.package-archive`).
  - Wired live determinate/indeterminate progress bars (`apk_download_progress_bar`) and compact **View Release** (`htmlUrl`) + **Copy Link** fallbacks (with `Clipboard` error handling and inline modal copy feedback) into both `SettingsProfileScreen` and `SettingsSheet`.
- **Android Manifest, `FLAG_SECURE` & Android 12–16 Notification Hardening (`AndroidManifest.xml`, `data_extraction_rules.xml`, `MainActivity.kt`, `LocalNotificationService`)**:
  - Hardened `AndroidManifest.xml` with `android:label="Domora"`, `android:allowBackup="false"`, `android:fullBackupContent="false"`, Android 12+ `android:dataExtractionRules="@xml/data_extraction_rules"` (blocking both cloud backup and Device-to-Device transfer to prevent Keystore/preferences desync), `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, `SCHEDULE_EXACT_ALARM`, `REQUEST_INSTALL_PACKAGES`, `application/vnd.android.package-archive` `<queries>`, and `flutter_local_notifications` v18 `ScheduledNotificationReceiver` / `ScheduledNotificationBootReceiver`.
  - Enabled `WindowManager.LayoutParams.FLAG_SECURE` in `MainActivity.kt` to block screenshots and OS recents previews while preserving `FlutterFragmentActivity`.
  - Upgraded `LocalNotificationService` with lazy single-flight Android 13+ notification permission requests (safe after `runApp()`), local wall-clock time conversion for daily digests, and automatic `exactAllowWhileIdle` → `inexactAllowWhileIdle` fallback when exact alarms are not permitted.
- **Unified Activity & Transaction History (`ActivityHistoryScreen`, `TodayScreen`, `SpendingBreakdownSheet`)**:
  - Added `ActivityHistoryScreen` combining all workspace transactions (standalone expenses, bill payments, and asset/maintenance logs), bills, tasks, assets, and documents into a chronological date-grouped feed (`Today`, `Yesterday`, `This Week`, `Month Year`) with search, live filter chips, per-currency transaction totals (`transactions_summary_card`), and tap-to-open detail sheets.
  - Wired **See all** on `Recent Records Activity` (`TodayScreen`) and **View All Transactions** inside `SpendingBreakdownSheet` to launch `ActivityHistoryScreen` on `All` and `Transactions` filters respectively.
- **Factory Erase Hygiene, Documentation & Automated Tests**:
  - Hardened `_performEraseAllData()` to delete `fieldValues`, `fieldDefinitions`, `SecureKeyStore` secrets, in-memory/persisted PIN lockout state, and active Google Sign-In sessions.
  - Removed the dead `docs/product/Domora_Product_Blueprint.md` link from `README.md`.
  - All **413 tests passed** for build 15, including coverage for encrypted file export, legacy import, onboarding restore/PIN, neutral profile defaults, monotonic vehicle PMS backfill guards, the APK updater, Android reminders, recurring bill payments, and activity history.

### Changed
- Replaced the default Flutter icons with the Domora logo for the Android launcher, web app, and browser favicon.

### Fixed
- New households now start as **My Household** with no pre-filled address (Settings prompts for an address and the Emergency Household Dossier shows **Not set** until configured).
- Historical vehicle maintenance expenses no longer regress the vehicle odometer or Next PMS targets backwards or create outdated PMS reminders.
- Updated the under-construction dialog to use the active theme's colors in dark mode.
- **Recurring Bill Manual Payment Anchoring (`BillRepositoryImpl`, `BillDetailSheet`)**:
  - Fixed `markBillAsPaid()` unconditionally auto-incrementing `dueDate` / billing periods and overwriting `paidAt` / `linkedExpenseRecordId` on every manually recorded payment.
  - Every manual payment still atomically logs a linked expense transaction, while `bills.paidAt` and `bills.linkedExpenseRecordId` stay pinned to the most latest non-deleted linked payment (`transactionDate DESC, createdAt DESC`).
  - Backfilled/historical or same-day repeat payments no longer shift `dueDate` forward; overdue recurring payments catch up to the next upcoming cycle after the latest payment while preserving the billing day-of-month, and `_ConfirmBillPaymentDialog` / SnackBar copy honestly reflect historical vs cycle-advancing logs.

## [0.1.0-alpha.14] - 2026-11-25

### Added
- **Life Records Remodel & Customizable Category Hierarchy (Drift Schema v9)**:
  - Hierarchical Categories: Added `Categories.parentCategoryId` (nullable self-referencing FK with `ON DELETE CASCADE`) and `categories_workspace_parent_idx` index, seeding `Bills & Expenses` (`cat-bills-expenses`) with 5 default sub-categories (`Bill`, `Subscription`, `Withdraw / Deposit`, `Maintenance`, `General Expense`) and topological backup/restore ordering.
  - Collapsible Boxed Sections (`RecordSectionCard`): Replaced the flat `Life Records` feed in `All` view with expandable/collapsible boxed category cards while keeping the upper search bar and filter chips; nested linked asset expenses/PMS tasks inside `AssetDetailSheet`, grouped `Bills & Expenses` by customizable sub-categories without duplicating paid-bill mirror rows, added an `Other Records` safety net, and fixed dark-mode badge contrast.
  - Category & Sub-Category Manager (`ManageCategoriesSheet`): Added interactive creation, renaming, and soft-archiving for custom top-level sections and `Bills & Expenses` sub-categories.
  - Unified Few-Click Creation (`QuickAddRecordSheet`): Replaced split AppBar icons with a single `+` quick-picker sheet routing across Money & Service (`Expense`, `Bill / Subscription`, `Maintenance`) and Items & Collections (`Vehicle`, `Appliance`, expandable `Other / Custom Section`), excluded `Bills & Expenses` from `AddAssetSheet`, decluttered Bill & Expense sheets with collapsible secondary drawers and dynamic custom sub-categories, and added the dedicated **Family Member** template (`cat-family`).
- **Recurring Subscriptions, Late Manual Logging & Pause/Cancel Lifecycle (Drift Schema v10)**:
  - Added `Bills.recurrenceCycle` (`Weekly`, `Monthly`, `Quarterly`, `Semi-Annual`, `Annual`) and `Bills.autoLogPayment` columns with timezone-safe UTC calendar-midnight date normalization, idempotent `processDueSubscriptions` auto-log catch-up (on launch, save/resume, and app foreground resume), `Paused` and `Cancelled` lifecycle controls (never back-charging missed cycles on resume), an **Actual Paid Date** picker with honest `Paid late` history logging, a reactive **Payment History** log inside `BillDetailSheet`, and `Due in Xd` / `Overdue` / `Paused` / `Cancelled` pills in `Life Records`.
- **Edit Asset Details with Locked Identity (`EditAssetSheet`)**:
  - Added transactional `updateAssetRecord` preserving locked hardware identity (`Brand`, `Model`, `VIN / Serial`) and category while allowing live editing of `Condition`, `Location`, `License Plate`, `Current Odometer`, `PMS Intervals` (with automatic Next Target PMS recalculation), `Estimated Value`, `Warranty`, `Notes`, `Family Member` fields, and custom fields; made `AssetDetailSheet` reactive to live updates.
- **Today Spending Breakdown Chart (`SpendingBreakdownSheet`)**:
  - Wired the `Spent in [Month]` card on `Today` to open a zero-dependency `CustomPainter` Donut Ring Chart with time-range pills (`This Month`, `3 Months`, `This Year`, `All Time`), mixed-currency notice, `<1%` share formatting, and expandable Category → Sub-Category totals.
- **Offline Metadata-Based Vault Auto-Matching (`VaultAssetMatcher`)**:
  - Added 100% offline boundary-safe matching across License Plate (score 100), Serial/VIN (95), Brand + Model (80), and Asset Title (60) backed by a single batched `watchLicensePlatesByWorkspace` stream and atomic `updateDocumentAssetLink`, powering live auto-preselection and 1-tap Connect/Unlink in `AddDocumentSheet`, `DocumentDetailSheet`, and `AssetDetailSheet`.
- **Centralized Comma Currency Formatting (`CurrencyFormatter`)**:
  - Added integer-precision `CurrencyFormatter` (`PHP 12,000.00`) and `ThousandsSeparatorInputFormatter` for live comma-formatted money inputs across Bills, Expenses, Assets, and `Today`.

### Fixed
- **Android 11+ Update Download (`ExternalUrlLauncher`)**: Added `http`/`https` `ACTION_VIEW` `<queries>` intents in `AndroidManifest.xml` and replaced silent `canLaunchUrl` gating in `SettingsProfileScreen` and `SettingsSheet` with direct external launch, `platformDefault` fallback, in-flight guards, and explicit error banners.
- **Vehicle PMS Dropdown Overflow & Wording**: Fixed `RenderFlex` overflow in `AddAssetSheet` by replacing `'Every 3/6/12 mos'` with `'3 months'` / `'6 months'` / `'12 months'` (`isExpanded: true`) and tightening truncated labels.
- **Maintenance Log Deletion & Linked Next PMS Cleanup**: Linked newly scheduled `Next PMS` tasks to their maintenance expense (`linkTaskToExpense`) and added a checked-by-default cascade-delete option in `ExpenseDetailSheet` (supporting both linked and legacy unlinked logs) while updating `ExpenseDetailSheet` to adaptive Light/Dark tokens.
- **Automated Tests**: Added 85 new unit, migration, repository, and widget tests across categories, bills/subscriptions, currency formatting, asset editing, PMS cascade deletion, spending breakdown, external URL launcher, and Vault auto-matching (276 total passing tests, 0 analysis issues).

## [0.1.0-alpha.13] - 2026-11-24

### Fixed
- Android & Web Google Sign-In Flow & Error Visibility:
  - `GoogleAuthService`: Passed `serverClientId` on non-web platforms (Android) and `clientId` on Web during `GoogleSignIn.initialize`, preventing Android `clientConfigurationError` failures. Added `lastError`, `formatError`, `usesWebSignInButton`, `authenticationEvents`, and `recordSignedInAccount` to distinguish user cancellation from real authentication failures.
  - Web Google Identity Services Button: Added `google_sign_in_web: ^1.1.3` with conditional web/stub imports (`google_sign_in_web_button_web.dart` / `google_sign_in_web_button_stub.dart`) to render the official GIS button and listen to `authenticationEvents` on Web.
  - `ConnectGoogleDriveConfirmationSheet`: Replaced SnackBar error reporting with an inline Sanctuary-themed status/error banner (`google_sign_in_status_banner`) inside a scrollable sheet (`SingleChildScrollView`), guarding against duplicate sign-in completions and preserving dark/light contrast.
  - Automated Tests: Added 10 unit and widget tests in `google_auth_service_test.dart` and `connect_google_drive_sheet_test.dart` covering Android/Web initialization, error formatting, inline status banners, and Web event-driven sign-in completion (191 total passing tests, 0 analysis issues).

## [0.1.0-alpha.12] - 2026-11-09

### Added
- Front-Page Terms of Service & Privacy Policy Mandatory Gate:
  - Welcome Step Consent Gate: Added an interactive terms agreement section on `WelcomeStep` with a designated checkbox (`terms_acceptance_checkbox`) and formatted links to "Terms of Service" and "Privacy Policy".
  - Strict Entry Gating: Both "Get Started" and "I already have a backup" actions are strictly disabled (`onPressed: null`) until the user checks the agreement box, preventing unconsented entry into the app.
  - `TermsAndPrivacySheet`: Sanctuary Archival modal bottom sheet with segmented switcher between "Terms of Service" and "Privacy Policy", outlining Domora's 100% on-device SQLite database, zero tracking, local AES encryption, user-owned Google Drive sandboxed backups (`drive.appdata`), BIP-39 recovery key self-custody, and MIT warranty disclaimers. Includes a primary "I Understand & Agree" action that synchronizes consent directly to the Welcome step.
  - Persistent Acceptance: Added `hasAcceptedTerms` preference in `AppPreferences` ensuring consent is saved upon proceeding.
  - Settings Legal Access: Added `terms_and_privacy_tile` under `PRIVACY & SECURITY` in `SettingsProfileScreen` allowing users to review the policies at any time post-onboarding.
- Visual Contrast & Dark Mode Collision Remediations:
  - Base Typography Dynamic Color Inheritance: Removed hardcoded `color` properties across all `AppTypography` base styles (`displayHero`, `pageHeader`, `sectionTitle`, `cardTitle`, `bodyPrimary`, `bodySecondary`, `caption`), allowing widgets to inherit the ambient text color from `DefaultTextStyle.of(context)`. Explicitly configured `lightTheme.textTheme` with light tokens and `darkTheme.textTheme` with calibrated dark tokens.
  - Zero-Boilerplate Theme Extension: Added `SanctuaryThemeContext` on `BuildContext` (`context.isDarkMode`, `context.surfaceCanvas`, `context.surfaceCard`, `context.textPrimary`, `context.textSecondary`, `context.textTertiary`, `context.borderSubtle`, `context.surfaceContainerLow`, `context.brandAccent`).
  - Onboarding Flow Dark Mode Harmonization: Removed hardcoded canvas backgrounds from `OnboardingScreen` `Scaffold` and `AppBar`. Converted option cards in `StorageChoiceStep` and recovery containers in `RecoveryKeyStep` to `context.surfaceCard`, eliminating white-on-white text collision on Dark Mode canvas. Themed `OnboardingProgressIndicator` active/inactive steps with high contrast tokens.
  - Records Screen Sheet & Metric Contrast: Updated `AddAssetSheet` and `AssetDetailSheet` container backgrounds to resolve `Theme.of(context).bottomSheetTheme.backgroundColor ?? Theme.of(context).cardColor`, eliminating stark white sheet clash with dark input fields. Replaced `AppColors.brandPrimary` on asset value, maintenance cost, and odometer metrics with `context.brandAccent` (`darkBrandSecondary` `#86CCA4`, achieving 8.9:1 WCAG AAA contrast against `darkSurfaceCard`).
  - Dark Mode Surface Polish (Batch 2):
    - `ConnectGoogleDriveConfirmationSheet` (Screen 12): Dynamically resolved modal background, grab handle, Drive icon container, badge container, and 3-Promises box to `context.surfaceContainerLow` and `context.borderSubtle`.
    - `SecurityStep` Biometric Ring Harmonization: Adapted concentric rings in dark mode with luminous sage alphas and migrated hardware enclave card to contextual tokens.
    - `AddExpenseSheet` & PMS Scheduling Dialog: Modal sheet surface now resolves adaptive background theme; styled form inputs (title, amount, odometer, notes) with `context.surfaceContainerLow` and contextual borders; converted PMS scheduling dialog to dark card tokens.
    - `SettingsProfileScreen` Dialogs & Pickers: Converted all 5 settings dialogs (`_openEditProfileModal`, `_openAutoLockDurationPicker`, `_openRecoveryKeyDialog`, `_openDataProtectionModal`, `_openEraseDataConfirmationModal`) and time picker to dark-mode responsive tokens (`ctx.surfaceCard`, `ctx.surfaceContainerLow`, `ctx.borderSubtle`, `ctx.textPrimary`, `ctx.textSecondary`, `ctx.brandAccent`).
    - `TasksScreen` Sheets & WCAG Contrast: Converted `_AddTaskSheet`, `_TaskDetailSheet`, and snooze modal to adaptive surfaces; task cards and empty states to `context.surfaceCard`; upgraded active cadence dots, action buttons, and spinners to `context.brandAccent` for >8:1 WCAG AA contrast against dark card background.
    - `VaultScreen` & Document Vault Dark Mode Harmonization: Converted `_VaultFilterChips` to `context.surfaceCard` and `context.textPrimary` with capsule pill borders, eliminating white pill glare and washed-out text on dark canvas. Resolved `AddDocumentSheet` and `DocumentDetailSheet` modal containers to `context.surfaceCard` with transparent bottom sheet backgrounds. Converted document card badges, icon circles, and `_confirmDeleteDocument` dialog to contextual dark tokens.
    - `AssetPickerTile` & `showAssetPickerModal` Dark Theme Polish: Wrapped modal sheet in `Material` with `context.surfaceCard`, `Clip.antiAlias`, and `context.brandAccent` icons, eliminating hardcoded white surfaces and ink ripple clipping on asset association workflows.
    - `EmergencyInfoSheet` Dark Theme Harmonization: Resolved sheet root background to `context.surfaceCard` and borders to `context.borderSubtle`, eliminating white modal sheet flash in Dark Mode. Converted grab handle, header shield container, identity card, and child property/bill/document cards to contextual theme tokens (`context.surfaceContainerLow`, `context.surfaceCard`, `context.brandAccent`).
    - `TodayScreen` Redesign & Bottom Navigation Active Pill (`Today — Dark` Design Parity):
      - Integrated Top Header Row: Replaced the standard `AppBar` with a custom top header inside `SafeArea` featuring the date caption above the bold greeting headline (`28px`), an `On-device` shield pill (`32px` height) opening `BackupSheet`, and a `44x44` bordered Settings icon button (`14px` radius).
      - Hero Status & 3-Column Metrics Card: Unified rounded card (`20px` radius) combining the reactive status banner (`"You're all caught up"` / `"Nothing needs your attention today."`) with a 3-column divided metrics row for `Tasks today`, `Overdue`, and `Bills due`.
      - 2-Column Interactive Summary Cards: Added tappable `Assets tracked` card (navigates to Records tab) and `Spent in [Month]` card (opens Expense logging) with `36x36` icon boxes and trailing chevrons.
      - 4-Tile "Quick add" Action Grid: Replaced 3-button row with four `80px`-tall cards for `Task`, `Asset`, `Expense`, and `Bill` with `context.brandAccent` icons.
      - "Set up your sanctuary" Progressive Onboarding Card: Added live `X of 3` progress tracker with 3-segment progress bar and interactive steps (`Add your first asset`, `Attach a receipt or warranty`, `Set a maintenance reminder`).
      - "Next 30 days" Section: Grouped `Bills & renewals` and `Maintenance` status rows with `Clear` / due count pills and `See all` navigation, while preserving interactive task completion and bill payment tiles underneath when obligations are due.
      - Bottom Navigation Bar Active Pill (`AppShell`): Added `56x30` rounded pill highlight (`context.brandAccent` at 16% alpha) around active navigation icons with subtle top border.
    - `AddBillSheet` & `BillDetailSheet` Responsive Overhaul & Dark Theme Polish: Resolved modal sheet containers to `Theme.of(context).bottomSheetTheme.backgroundColor ?? context.surfaceCard`, eliminating white modal flashes in Dark Mode. Separated Utility Type into its own full-width row with `isExpanded: true` and `context.brandAccent` icons. Replaced cramped 50/50 split with a responsive Currency selector (flex 3) and `Amount Due *` field (flex 7), eliminating mobile label truncation (`Amount Due (PH...)`). Upgraded billing period buttons and due date field into touch-friendly cards ($\ge 44$px and $\ge 48$px min-height) with `context.surfaceContainerLow`, `context.borderSubtle`, `context.brandAccent`, and tap-to-clear actions. Converted payment confirmation and delete dialogs to contextual dark tokens.
- Sanctuary Archival Dark Theme Engine:
  - Centralized Semantic Dark Tokens on `AppTheme`: Added 9 dark design constants (`darkSurfaceCanvas`, `darkSurfaceCard`, `darkSurfaceContainerLow`, `darkBorderSubtle`, `darkBrandPrimary`, `darkBrandSecondary`, `darkTextPrimary`, `darkTextSecondary`, `darkTextTertiary`).
  - Material 3 Dark `ThemeData`: Configured dark canvas (`#121614`), elevated slate cards (`#1A201C`), inputs (`#222925`), and borders (`#2B342F`) matching Sanctuary Archival geometry.
  - Reactive `themeModeProvider`: State notifier in `app_preferences.dart` coordinating instant app-wide theme switching across `'light'`, `'dark'`, and `'system'` without app restarts.
  - Connected `MaterialApp` in `main.dart` with `theme: AppTheme.lightTheme`, `darkTheme: AppTheme.darkTheme`, and `themeMode: themeMode`.
  - Upgraded Appearance Segmented Control in `SettingsProfileScreen` to dynamically highlight active theme and reactively trigger theme switches.
- Direct APK 1-Tap Download on GitHub Release Update Checker:
  - Extracted release asset parsing engine checking for binaries ending in `.apk` with non-null `browser_download_url`.
  - Prominent "Download APK" button with `Icons.download_rounded` launching direct APK download via `LaunchMode.externalApplication`.
  - Honest fallback to "View Release" with `Icons.open_in_new_rounded` when an update tag has no uploaded APK asset yet.
- Native Biometric Hardware Enclave Authentication & App Lock Engine (Stage 11):
  - Integrated `local_auth` cross-platform biometric framework and updated Android `MainActivity` to `FlutterFragmentActivity` to support hardware enclave biometric dialogs.
  - `BiometricService`: Safe platform wrapper providing `isDeviceSupported`, `canCheckBiometrics`, and `authenticate` with defensive fallback on unsupported platforms and unit test harnesses.
  - `AppLockScreen` (Screen 4): Sanctuary-designed lock screen with warm canvas, concentric sage circle branding, fingerprint glyph, and primary "Unlock with Biometrics" trigger plus "Quick Unlock (Alpha Fallback)".
  - Lifecycle Auto-Lock Observer: `WidgetsBindingObserver` in `main.dart` monitoring backgrounding elapsed time against configured `autoLockDuration` ('Immediately', 'After 1 minute', 'After 5 minutes', 'After 15 minutes') to automatically re-lock the vault.
  - Navigator Leak Protection: Implemented global lock overlay via `MaterialApp.builder` and `Offstage`, ensuring all backgrounded routes, dialogs, and sheets are completely concealed while locked and restored intact upon authentication.
  - Onboarding Security Step Integration: Removed under-construction notice on `SecurityStep` biometric shield, allowing direct toggle and live visual feedback.
- Google Drive Cloud Redundancy UI & Zero-Knowledge Confirmation Sheet (Design Screens 11 & 12):
  - Live Google OAuth2 Web Client ID Integration: Added `google_sign_in: ^7.2.0`, configured Client ID `767402822106-btgbm208ccgv8n6fsh2g8umnajsimg44.apps.googleusercontent.com` in `web/index.html` meta tags and `GoogleAuthService`.
  - Sandboxed `drive.appdata` Scope: Restricts authorization strictly to Domora's isolated application folder on Google Drive, preserving complete zero-knowledge isolation from personal user documents.
  - `ConnectGoogleDriveConfirmationSheet` (Screen 12): Upgraded to interactive stateful modal with `PopScope(canPop: !_isLoading)` gesture lock during in-flight OAuth2 handshake, real-time loading feedback, error fallback snackbars, and authentic account email resolution (`account.email`).
  - Settings Backup & Restore Active State (Screen 11): Interactive Google Drive Backup card displaying active/paused status, connected email badge, master synchronization switch, "Back up on Wi-Fi only" toggle, and "Back up now" manual trigger with honest timestamp tracking.
  - 12-Word Recovery Passphrase Sheet: Added "Recovery Key" access row under the active Google Drive card allowing users to review and copy their BIP-39 recovery passphrase anytime.
  - Sign Out & Disconnect Flow: Added "Sign out of Google" action safely disconnecting from `GoogleSignIn`, clearing account metadata, and reverting storage mode to pure local offline.
  - Onboarding Integration: Replaced under-construction placeholder on Option 2 ("Continue with Google") in `StorageChoiceStep` with direct launch of `ConnectGoogleDriveConfirmationSheet`.
  - Refactored `_buildBackupCard` with extracted row components (`_buildExportDataRow`, `_buildPrintEmergencySheetRow`, `_buildSanctuaryRestoreRow`), ensuring consistent access to JSON vault snapshots and emergency info in both connected and disconnected states.
- Emergency Household Dossier & Export Engine (Stage 11):
  - `EmergencyInfoSheet` Sanctuary-styled modal bottom sheet compiling critical household information for family or executors.
  - Reactive extraction of household identity (name & address from `AppPreferences`), essential property & vehicles with VIN/plate and serials, utility obligations & account numbers, and vital documents/policies with registration metadata.
  - Unfiltered Cross-Feature Stream Binding: Wired to `dashboardBillsStreamProvider` and `dashboardDocumentsStreamProvider` to guarantee transient UI tab filters do not inadvertently mask utility accounts or legal deeds in the dossier.
  - 1-Tap "Copy Dossier" Action: Formats an organized markdown/plain-text emergency dossier with timestamps and writes directly to system clipboard (`Clipboard.setData`) with visual SnackBar feedback.
  - Robust UI Protections: Fully tokenized with Sanctuary design tokens (`AppColors`, `AppTypography`), layout overflow protection for long addresses, and solid `AppColors.surfaceCard` with `AppTheme.sheetRadius` (24px).
  - Integrated into `SettingsProfileScreen` replacing legacy under-construction notice on the 'Print Emergency Info Sheet' row.
- UI Versioning Standardization:
  - Standardized consumer-facing UI surfaces (e.g. Settings footer and headers) to display clean `Domora v0.1.0` (`AppConstants.displayVersion`), removing pre-release channel noise from primary user touchpoints.
  - Preserved full technical versioning (`Build 12 • Offline Sanctuary (alpha.12)`) in the technical "App Version & Updates" diagnostic tile for GitHub releases tracking.
- Flexible Asset Management & Category Engine (Blueprint Alignment):
  - Drift SQLite Schema Migration (v7 -> v8):
    - Added `warrantyExpiryDate` (nullable DateTime) to `Assets` table.
    - Added `archivedAt` (nullable DateTime) to `Categories` table for soft-archival without data loss.
    - Created relational `FieldDefinitions` and `FieldValues` tables with foreign keys and cascading delete for typed user-defined and template custom fields.
    - Verified non-destructive migration on legacy databases and existing vehicle/property records.
  - Category Architecture Expansion:
    - Added built-in seed categories for `Furniture` (`cat-furniture`) and `Tools` (`cat-tools`), expanding system categories to 7.
    - Preserved existing `Family` records while isolating asset workflows to valid physical asset templates.
    - Added category management capabilities (`createCategory`, `archiveCategory`, `renameCategory`) with in-sheet `+ Add New Category` creation dialog.
  - Category-Adaptive Form UX (`AddAssetSheet` & `AssetDetailSheet`):
    - Replaced fixed one-size-fits-all form with adaptive category templates:
      - **Vehicle**: License plate (custom field), odometer, PMS distance & time intervals. Strictly isolates PMS schedule generation to vehicles (`cat-vehicles`).
      - **Property**: Address / location, Title / Deed number (custom field).
      - **Appliance & Electronics**: Brand, model, serial number, warranty expiry date.
      - **Furniture & Tools**: Material / construction details, room / placement location, condition.
      - **General**: Streamlined universal fields.
    - Non-destructive category switching: changing categories preserves user-entered data without discarding inputs.
    - ISO 4217 Currency Selection: Replaced hardcoded PHP with explicit multi-currency selector (`PHP`, `USD`, `EUR`, `JPY`, `GBP`, `SGD`, `AUD`, `CAD`) storing integer minor units.
    - Collapsible Sheet UX: "Warranty, Dates & Notes" and "Custom Fields" accordions keeping core fields within 600px viewport.
    - Detailed Inspection: `AssetDetailSheet` displays active/expired warranty badges, multiline notes, and custom key-value attributes.
  - Backup & Restore Compatibility:
    - Serialized `fieldDefinitions`, `fieldValues`, `warrantyExpiryDate`, and `archivedAt` into `BackupPayload` with SHA-256 integrity checksum.
    - Enforced reverse foreign-key deletion ordering in `restoreBackup` under `PRAGMA foreign_keys = ON` preventing constraint violations.
- 75 new automated unit, repository, migration, and widget tests covering emergency dossier rendering, Google Drive live redundancy flows, native biometric lock enforcement, dark theme switching, visual contrast collision verification, mandatory terms consent gating, flexible asset templates, Document Vault dark theme contrast, Today dashboard metrics contrast, and Utility Bills responsive dark theme layout (181 total passing tests, 0 analysis issues).

## [0.1.0-alpha.11] - 2026-11-09

### Added
- Tasks & Routines Screen Overhaul (Stage 10):
  - Visual Agenda Hierarchy: Overdue bucket, Today counter badge, and Upcoming cadence routines with visual recurrence tags (`Every 3 months`, `Weekly`, `Yearly`).
  - Mindful Home Pace Banner: Encouraging progress summary and daily cadence pacing.
  - Interactive Snooze & Reschedule Action: Modal sheet allowing 1-tap rescheduling (`Tomorrow`, `Next Week`, or custom calendar date) updating Drift database in an atomic transaction.
  - Task Creation Flow: Reusable `AssetPickerTile` integration, recurrence selector, and status chips.
- First-Run Sanctuary Onboarding Flow:
  - 5-Step Carousel: Welcome hero screen with encryption assurance, How It Works zero-knowledge cards, Local Storage choice, Biometric App Lock configuration, and 12-Word BIP-39 Passphrase Recovery screen.
  - App Preferences Persistence: Local JSON-backed persistence (`app_preferences.json`) tracking onboarding completion, storage mode, and biometric lock state across app launches.
  - Modal Surface Opacity & Radius Standardization: Standardized all 9 bottom sheets to use solid `surfaceCard` backgrounds with `AppTheme.sheetRadius` (24px), eliminating transparency bleed-through.
- Full Settings & Profile Screen:
  - Sanctuary Profile Card: Editable household name and address with persistent storage in `AppPreferences`.
  - Privacy & Security Management: Biometric App Lock toggle, configurable Auto-lock duration ('Immediately', 'After 1 minute', 'After 5 minutes', 'After 15 minutes'), and *"How your data is protected"* explainer sheet.
  - Storage Usage Breakdown: Calculated on-device SQLite database and document vault sizes with a one-tap cache-clearing action.
  - Danger Zone Data Wipe: Red warning card opening confirmation modal requiring typing exact token "ERASE" to confirm, purging all Drift database tables in foreign-key order, wiping preferences, and resetting to the onboarding flow.
  - GitHub Releases Update Checker: Embedded update checking with release tier detection and external download launcher.
- Background Local Notifications Engine:
  - Added `flutter_local_notifications` and `timezone` for cross-platform local notification scheduling.
  - `NotificationService`: Channel registration (`domora_household_channel`, High importance), timezone-aware daily household digest scheduling, task due date alerts, and defensive non-crashing fallbacks for unit test harnesses and desktop platforms.
  - Seamlessly bound daily reminder time picker in `SettingsProfileScreen` to schedule daily recurring household notifications.
- 23 new automated unit and widget tests covering tasks overhaul, onboarding flow, settings screen interactions, and notification scheduling (106 total passing tests, 0 analysis issues).

## [0.1.0-alpha.10] - 2026-11-08

### Added
- Vehicle PMS Limits & Maintenance Auto-Scheduling Engine (Stage 9):
  - Drift SQLite Schema Migration (v6 -> v7): Added `odometerReading`, `pmsDistanceIntervalKm`, `pmsTimeIntervalMonths`, `nextPmsDueDate`, and `nextPmsOdometerTarget` to `Assets` table. Added `odometerReading` to `Expenses` table.
  - Chronological Odometer Integrity: `ExpenseRepositoryImpl` synchronizes vehicle mileage on maintenance logging, with monotonic guards preventing older backfilled receipts from overwriting a higher current odometer reading. Zero-drift calendar month math replaces 30-day interval approximations.
  - Automated Next-PMS Reminder Workflow: Logging maintenance with an odometer reading prompts the user to auto-schedule the upcoming PMS reminder task (`Next PMS ($nextTargetMileage km) - $vehicleTitle`) and persists target milestones to the vehicle asset.
  - Reusable UI & Usability Polish:
    - Extracted `AssetPickerTile` and `showAssetPickerModal` with full Riverpod `AsyncValue` loading and error states, eliminating floating popup dropdown menu misalignments in bottom sheets.
    - Added Vehicle PMS Limits & Odometer configuration section to `AddAssetSheet` and inspection rows to `AssetDetailSheet`.
    - Protected bottom sheets against accidental dismissal and draft reset during app switching.
    - Added subtle version indicator (`Domora v0.1.0 • Offline Sanctuary`) at the footer of `TodayScreen`.
- Vehicle Service History Timeline & Asset Attachments:
  - Interactive `_AssetServiceHistorySection` in `AssetDetailSheet` rendering chronological maintenance events, recorded odometer mileage, mileage delta from previous service (`+$delta km delta`), and costs.
  - Direct 1-tap document attachment button on assets and reactive `_AssetLinkedDocumentsSection` displaying attached warranties, manuals, or titles.
- Device File Picker & Sanctuary Document Vault Storage:
  - Integrated `file_picker` and Android storage permissions in `AddDocumentSheet` to select device files (PDF, images, Office docs, text) with automatic extraction of file name, byte size, and MIME type.
  - Local persistence copying picked files into the app documents vault folder (`app_flutter/vault/`) with persistent `filePath`.
  - Integrated `open_filex` for 1-tap local document opening and inspection in `DocumentDetailSheet`.
- App Settings & Live GitHub Software Update Checker:
  - Added Settings & Preferences sheet (`SettingsSheet`) triggered from upper-right app bar action in `TodayScreen`.
  - Declared `INTERNET` and `ACCESS_NETWORK_STATE` permissions in `AndroidManifest.xml`.
  - Automated network update checker querying GitHub Releases API with offline fallback and direct release download launcher via `url_launcher`.
- Automated test suites in `test/features/records/service_history_test.dart` and `test/features/today/settings_sheet_test.dart` (83 total passing tests, 0 analyzer issues).

## [0.1.0-alpha.9] - 2026-11-07

### Added
- Household Utilities & Recurring Bills Engine (Stage 8):
  - Schema Migration (v5 -> v6): Added `Bills` specialized table linked 1-to-1 to a parent universal `Record` with financial integer precision in minor units (`amountDueMinor`), ISO currency codes (`currencyCode`), utility type taxonomy (`electricity`, `water`, `internet`, `rent`, `insurance`, `subscription`, `trash`, `other`), provider/account details, billing period, due date, payment status (`unpaid`, `paid`, `overdue`, `cancelled`), and payment timestamp (`paidAt`). Added `linkedBillRecordId` on `Expenses` table.
  - Automated Transactional Bridge: Calling `markBillAsPaid` automatically logs a linked `Expense` entity with `expenseCategory: 'utility'`, bridges relationships between the bills and expenses tables, and updates bill status atomically within a single SQLite transaction, preventing duplicate entry and rolling into total workspace expenses.
  - Backup & Dataset Portability Integration (Schema v6): `BackupManifest` and `BackupRepositoryImpl` serialize, validate SHA-256 integrity, and atomically restore `bills` with complete topological foreign-key ordering and zero data corruption.
  - Presentation & UI Engine:
    - `AddBillSheet`: Full utility bill obligation creation with utility type selector, integer minor precision, date pickers for billing period and due date, optional asset linking, and validation.
    - `BillDetailSheet`: Detailed inspection modal showing utility type icons, due date, account/provider details, 1-tap "Mark as Paid" with payment confirmation dialog, and "Move to Trash" soft deletion.
    - `TodayScreen`: Dedicated "Upcoming & Overdue Bills" focus section with `_BillFocusTile`, status badges (`DUE SOON`, `OVERDUE`), and reactive update feeds.
    - `RecordsScreen`: Added `Add Utility Bill` action in AppBar and polymorphic card tapping routing `bill` records directly to `BillDetailSheet`.
- 8 new automated unit and widget tests covering Drift schema v6, automated expense bridge, date boundary logic (`isDueToday`, `isPastDueAt`), backup/restore integrity, and AppShell UI navigation flows (76 total passing tests, 0 analysis issues).

## [0.1.0-alpha.8] - 2026-11-06

### Added
- Reliability, Backup & Dataset Portability Engine (Stage 7):
  - Pure domain models `BackupCounts`, `BackupManifest`, `BackupPayload`, and `BackupValidationResult` with cryptographic SHA-256 integrity verification.
  - `BackupRepositoryImpl` extracting and restoring all 7 workspace tables (`workspaces`, `categories`, `records`, `assets`, `tasks`, `documents`, `expenses`) with topological foreign-key ordering.
  - Atomic transactional restore routine (`_db.transaction`) guaranteeing complete rollback on corrupted archives or foreign-key violations, preventing database corruption.
  - Sanctuary Archival Presentation Sheet (`BackupSheet`):
    - Export Vault: live vault statistics, one-click backup generation, manifest summary, SHA-256 fingerprint chip, clipboard copy, and expandable JSON preview.
    - Restore Vault: clipboard paste, pre-restore schema & SHA-256 verification, destructive overwrite warning dialog, complete workspace replacement toggle, and automatic multi-feature reactive stream invalidation.
  - Interactive Sanctuary Badge on `TodayScreen` app bar providing instant one-tap access to Sanctuary Archival & Backup engine.
- 10 new automated unit and widget tests covering backup creation, format version validation, checksum tampering rejection, atomic rollback, and UI backup/restore workflows (68 total passing tests, 0 analysis issues).

## [0.1.0-alpha.7] - 2026-11-06

### Added
- Schema Migration (v4 -> v5): Added `Expenses` table with foreign key indices on `linkedAssetRecordId`, `linkedTaskRecordId`, and `transactionDate`. Enforces exact financial minor-unit integer precision (`amountMinor`), ISO currency codes (`currencyCode`), and `ON DELETE SET NULL` upon parent asset or task deletion.
- Pure domain models `ExpenseItem`, `RecordWithExpense`, and `ExpenseCategory` enum (`maintenance`, `purchase`, `utility`, `service`, `subscription`, `other`) with currency formatting and payment method mapping.
- `ExpenseRepositoryImpl` providing atomic dual-table record transactions, reactive filtered streams (`watchExpensesByWorkspace`), and parent-decoupling outer joins enforcing `deletedAt.isNull()`.
- Total Cost of Ownership (TCO) Engine:
  - `AssetDetailSheet` computes and displays purchase price, accumulated maintenance/expenses, and Total Ownership Cost (Purchase Price + Maintenance) via reactive `assetTotalExpensesProvider`.
  - Direct "Log Maintenance / Expense" shortcut action on `AssetDetailSheet` pre-populating the linked asset record.
- Today Dashboard Financial Rollup:
  - Added live `Recorded Expenses` metric card bound to `workspaceTotalExpensesProvider`.
  - Added `Log Cost` quick action button opening `AddExpenseSheet`.
  - Integrated expense activity into `Recent Records Activity` feed with dedicated `EXPENSE` tag and `ExpenseDetailSheet` inspection.
- 9 new automated unit and widget tests covering expense lifecycle, task/asset linking, cascading nullification, TCO calculations, and dashboard financial feeds (58 total passing tests, 0 analysis issues).

## [0.1.0-alpha.6] - 2026-11-05

### Added
- Flutter Web platform compilation support with `drift_flutter` and official WebAssembly SQLite binaries (`sqlite3.wasm` and `drift_worker.js` in `web/`).
- Shared database connection abstraction (`_openConnection`) providing native SQLite on mobile/desktop and WebAssembly in browsers.

## [0.1.0-alpha.5] - 2026-11-05

### Added
- Schema Migration (v3 -> v4): Added `Documents` table with dedicated foreign key index on `linkedAssetRecordId` and `documentType`, supporting full cascading deletes and `ON DELETE SET NULL` upon parent asset deletion.
- Pure domain models `DocumentItem`, `RecordWithDocument`, and calibrated `DocumentType` enum (`warranty`, `receipt`, `manual`, `deed`, `idCard`, `general`) with formatted file size computation.
- `DocumentRepositoryImpl` with transactional atomic record insertion, soft-deletion, and reactive filtered streams (`watchDocumentsByWorkspace`, `getDocumentsByWorkspace`).
- Interactive `VaultScreen` in persistent 4-tab application shell replacing the final placeholder:
  - Horizontal filter chips (`All`, `Warranty`, `Receipt`, `Manual`, `Deed / Title`, `ID Card`).
  - Document cards with document type iconography, file metadata, and linked asset association badges.
  - Quick document creation modal (`AddDocumentSheet`) supporting file title, filename, category selection, file size, optional notes, MIME type auto-detection, and optional asset association.
  - Document detail inspection sheet (`DocumentDetailSheet`) with full archival metadata and soft-delete confirmation dialog.
- Riverpod providers (`documentRepositoryProvider`, `selectedVaultFilterProvider`, `activeDocumentsStreamProvider`, `dashboardDocumentsStreamProvider`, `activeAssetsStreamProvider`).
- Comprehensive unit and widget tests in `test/features/vault/document_repository_test.dart` and `test/features/navigation/app_shell_test.dart` (49 total passing tests, 0 analyzer issues).
- Full application milestone reached: 100% of all 4 bottom tabs (`Today`, `Records`, `Vault`, `Tasks`) are interactive and powered by offline-first SQLite queries with zero mock metrics or inert placeholder screens.

## [0.1.0-alpha.4] - 2026-11-04

### Added
- Interactive `TodayScreen` dashboard replacing placeholder in the persistent 4-tab application shell.
- Dedicated, unfiltered dashboard stream providers (`dashboardTasksStreamProvider`, `dashboardRecordsStreamProvider`) guaranteeing strict metric isolation from transient UI tab filters.
- Temporal Sanctuary greeting header with time-calibrated greetings ("Good morning", "Good afternoon", "Good evening") and localized date headers.
- Real-time summary metric cards displaying live counts for Pending Tasks, Overdue alerts, and Total Registered Assets with scale-down overflow protection.
- Quick action shortcuts to launch `AddTaskSheet` and `AddAssetSheet` modals directly from the dashboard.
- "Today's Focus & Deadlines" agenda with priority-sorted overdue/due-today tasks, direct completion checkoff, and calm reassurance card when all items are caught up.
- Recent activity feed displaying chronological updates across assets and tasks with direct modal inspection.
- 2 new widget tests covering live dashboard metrics, focus completion, quick asset creation, and strict filter tab isolation (42 total passing tests).

## [0.1.0-alpha.3] - 2026-11-04

### Added
- Schema Migration (v2 -> v3): Added `Tasks` table with composite index (`status`, `dueDate`) and foreign key relationships (`taskRecord` cascade delete, `tasksForAsset` setNull on asset delete).
- Domain entities `TaskItem`, `RecordWithTask`, `TaskPriority`, and `TaskStatus` with deadline calculation helpers (`isDueToday`, `isOverdue`).
- `TaskRepositoryImpl` with transactional creation, status toggles, soft deletion, and reactive Drift streams.
- Interactive `TasksScreen` in persistent 4-tab shell with:
  - Scrollable filter chips (`Pending`, `Completed`, `All`).
  - Interactive status checkbox toggles with immediate database persistence.
  - Priority badges (`Urgent`, `High`, `Medium`, `Low`) aligned with Sanctuary design tokens.
  - Overflow-protected linked asset badges and deadline indicators.
  - Quick task creation bottom sheet (`_AddTaskSheet`) with date picker and optional asset linking.
  - Task detail inspection sheet (`_TaskDetailSheet`) with status toggles and safe soft-delete confirmation.
- 7 new automated unit and widget tests covering task creation, asset link cascading `setNull`, deadline discrimination, and UI tab workflows (40 total passing tests).

## [0.1.0-alpha.2] - 2026-11-04

### Added
- Schema Migration (v1 -> v2): Added `Categories` table with composite indexing and `categoryId` column to `Records` table with foreign key constraint.
- `Category` domain entity and `CategoryRepositoryImpl` providing category queries, custom creation, and reactive stream watching.
- Automatic seeding of 5 core sanctuary categories (`Properties`, `Vehicles`, `Appliances`, `Electronics`, `Family`) during cold boot.
- Multi-field search (title, description, brand, model, serial number, location) and category filtering in `RecordRepositoryImpl`.
- Real-time search bar and horizontal category chips on `RecordsScreen` wired to Riverpod notifiers (`recordSearchQueryProvider`, `selectedCategoryFilterProvider`).
- Asset inspection bottom sheet (`_AssetDetailSheet`) displaying full metadata, hardware specs, purchase value, and soft-delete confirmation dialog.
- 8 new unit and widget tests verifying schema migration, category repository seeding, real-time search filtering, and detail inspection sheet soft-deletion (33 total passing tests).

## [0.1.0-alpha.1] - 2026-11-04

### Added
- Offline-first SQLite persistence engine using Drift with WAL mode, foreign key cascade enforcement, and composite indexing.
- Pure domain models and repository contracts for `Workspace`, `Record`, and specialized `Asset` entities.
- Sanctuary Archival design system tokens (`AppColors`, `AppTypography`, `AppTheme`) based on Stitch design specs.
- Core 4-tab mobile application shell (`AppShell`) with active Riverpod state management and tab persistence via `IndexedStack`.
- Interactive `RecordsScreen` bound to live Drift reactive streams with real-time asset capture bottom sheet.
- Noticeable in-progress feedback dialogs (`showUnderConstructionNotice`) adhering to anti-mocking discipline.
- Automated test suite covering relational schemas, repositories, widget navigation, and stream lifecycle (25 passing tests).

## [0.1.0-alpha.0] - 2026-11-04

### Added
- Initialized repository and linked remote origin (`https://github.com/Johnjulve/Domora.git`).
- Integrated comprehensive product and architectural blueprint in `docs/product/Domora_Product_Blueprint.md`.
- Bootstrapped Flutter application skeleton (`com.domora.domora`) targeting Dart 3.12+ and Flutter 3.44+.
- Established standard Flutter and platform-specific `.gitignore`.
- Documented project vision, architectural stack, and roadmap in `README.md`.
