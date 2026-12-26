# Posarus

![Version](https://img.shields.io/badge/version-1.4.1%2B23-darkgreen)
![Stage](https://img.shields.io/badge/stage-1.4.1-brightgreen)
![Platform](https://img.shields.io/badge/platform-Android%20%7C%20Windows-lightgrey)
![Framework](https://img.shields.io/badge/built%20with-Flutter-02569B)

**Posarus** is an offline-first, encrypted point-of-sale and inventory app for small shops. Its name pairs **"POS"** with a subtle nod to *arus* - Indonesian for a current or flow - evoking the everyday rhythm of retail and a more independent, privacy-conscious approach to shop tools.

Built with Flutter for **Android and Windows**, Posarus keeps shop data on the device in an encrypted database. Core point-of-sale features do not require an account, server, or internet connection.

> **Version in this branch:** `1.4.1+23`
>
> Latest published release: `1.4.1+23` for Android and Windows. It builds on
> the `1.1.0+18` stable line (dashboard home, drawer navigation, split settings
> pages) and adds the full signed packet loop: **Kirim Data ke O&A** on the C&W
> home hands its `PSREV01` packet to the O&A app, and **Terima Katalog dari
> O&A** imports the catalog return packet. O&A signs that packet with its own
> per-installation Ed25519 key; the public key travels in the pairing
> invitation, and its fingerprint appears in Settings -> System Info. It also
> carries the store timezone and the store receipt profile through pairing and
> catalog imports. The `1.4.0+22` line adds two-page device pairing, a grouped
> Audit page with readable names, quick-cash buttons and O&A-style history in
> C&W, shared supplier/category pickers, optional buy prices with persistent
> restock drafts, receipt appearance settings, and a portrait-locked Android
> build. It also includes the standalone catalog menu for both C&W roles,
> supplier-first restock batches backed by a new purchase ledger,
> QRIS/transfer payments in O&A, batch history for C&W, and C&W receipts that
> match O&A. The `1.4.1+23` patch makes every receipt-style control show its
> effect immediately, keeps receipt alignment on the header only, and adds a
> **Batalkan batch** action to the C&W warehouse screen for unsaved stock.

## Download

Latest release: <https://github.com/hahahaifits/posarus/releases/tag/v1.4.1>

| Asset | Use |
|---|---|
| `posarus-owner-1.4.1+23-arm64.apk` | Android O&A app (`com.posarus.app`), arm64-v8a only. |
| `posarus-cw-1.4.1+23-arm64.apk` | Android C&W app (`com.posarus.cw`), arm64-v8a only. |
| `posarus-windows-1.4.1+23.zip` | Windows builds for both apps. Extract the whole folder and run `posarus.exe` inside `windows-owner` or `windows-cw`; the builds are unsigned, so SmartScreen may ask for **More info** -> **Run anyway**. |

This release has no `.exe` installer; Windows ships as a zip (same as
`1.2.0+20`).

Android needs "install from unknown sources" enabled for the browser or file
manager used to open the APK. Updates keep existing data as long as the same
package is installed.

---

## Features

- **Point of sale:** create transactions, select products, record cash payments, and calculate change.
- **Products and inventory:** manage products, prices, units, and stock.
- **Product scanning:** use the Android camera to scan products and add them to the cart.
- **Purchases and stock:** record restocking, stock adjustments, and transfers between warehouses.
- **Transaction history:** view transaction details and void transactions with admin authorization.
- **Reports:** monitor sales and stock. Gross profit calculations include only items with known costs; total revenue is still shown in full.
- **Backup and restore:** create and restore encrypted `.enc` backup files on Android and Windows.
- **Automatic backups:** configure backup schedules and retention with admin authorization.
- **Store settings:** manage store settings, staff PINs, staff directory, and the cashier/warehouse session limit.
- **Two app roles:** the `O&A` app (owner/admin, main database) and the `C&W` app (cashier/warehouse, separate temporary databases) are paired offline with signed invitation/response files. Data packets travel both ways as encrypted `.enc` files: device events go to `O&A`, and a signed catalog return packet goes back to the paired `C&W` device.
- **Diagnostics:** export sanitized diagnostic logs to help investigate issues.

---

## Core Principles

- **Local data:** shop data stays on the device. Devices pair offline by exchanging signed files; there is no cloud synchronization, and cashier/warehouse devices never open the main database.
- **Integer-based money and quantities:** rupiah values and stock quantities are not stored as fractional numbers.
- **Ledger-based inventory:** every stock change is recorded as a new movement. The movement history is append-only; corrections are recorded as new movements rather than edits or deletions.
- **Atomic transactions:** each business event, such as a sale or restock, is written in a single database transaction.
- **UTC timestamps:** timestamps are stored in UTC.

---

## Security and Backups

- The local database is encrypted with **SQLCipher** through `package:sqlite3` and build hooks.
- When opening the database, the app checks that SQLCipher is available. If encryption is unavailable, the app stops instead of silently falling back to plain SQLite.
- The database key is randomly generated and wrapped using key material derived from the admin password. The password is not stored as plain text.
- The recovery key is shown during store setup. Keep it somewhere safe outside the app; a lost recovery key cannot be recovered.
- Staff PINs are used for app-level authorization and audit records. **A staff PIN is not an additional layer of database encryption.**
- The pairing PIN (created with an invitation) is separate from each staff member's personal login PIN. The `C&W` device rejects a personal PIN that matches the pairing PIN; the pairing PIN is only for importing/exporting pairing files.
- Backups use a consistent database snapshot, packaged as an encrypted `.enc` file. Do not copy the raw database file as a substitute for using the backup feature.
- Restore validates the backup before replacing the active database. The app also creates a safety backup of the existing database before replacement.

> **Security note:** Encryption protects the database file while the app is closed. While the database is in use, its data is present in the process memory. Protection against malware or rooted devices is outside the app's security guarantees.

---

## Technology

| Component | Stack |
| :--- | :--- |
| **App and UI** | Flutter, Dart |
| **Database** | SQLite with SQLCipher 4, through `package:sqlite3` 3.x and build hooks |
| **Cryptography** | PBKDF2-HMAC-SHA256, HKDF-SHA256, and AES-256-GCM |
| **Camera scanning** | `mobile_scanner` |
| **Backup file picker** | `file_selector` (Android Storage Access Framework and Windows file dialog) |
| **Target platforms** | Android and Windows |

---

## Architecture Overview

```text
lib/
  core/
    crypto/       # KDF, encryption, key slots, and recovery keys
    db/           # Connections, SQL, migrations, and database audits
  domain/
    backup/       # Snapshots, backup packages, and restore
    services/     # Costing and transaction domain services
  features/       # UI organized by feature
```

The UI calls domain services; features do not access the database directly. Write SQL belongs in the database layer, while report read queries belong in the query layer defined by the architecture. For details about layers, dependency boundaries, the schema, and technical rules, see:

- `docs/architecture.md`
- `docs/rules.md`
- `docs/schema_v2.md`

---

## Running the Project

### Requirements

- **Flutter SDK** with a Dart SDK version that satisfies the constraints in `pubspec.yaml`
- **Android SDK** to run or build the Android app
- **Windows** and the Flutter Windows toolchain to run or build the Windows app

### Install Dependencies

```bash
flutter pub get
```

### Run the App

Make sure a device or emulator is available in `flutter devices`, then run one of the following:

```bash
flutter run -d android
flutter run -d windows
```

> Android device names may vary. If needed, replace `android` with the device ID shown by Flutter.

### Run Analysis and Tests

```bash
flutter analyze
flutter test --timeout 120s
```

### Build Debug Versions

```bash
# Aplikasi O&A (Pemilik/Admin, DB Utama) - flavor baku.
flutter build apk --debug --flavor owner -t lib/main_owner.dart
flutter build windows --debug -t lib/main_owner.dart

# Aplikasi C&W (Kasir/Gudang, berkas temp).
flutter build apk --debug --flavor cw -t lib/main_cw.dart
flutter build windows --debug --flavor cw -t lib/main_cw.dart
```

> Android memakai dua `applicationId` terpisah (flavor `owner`/`cw`), sehingga
> kedua aplikasi bisa terpasang berdampingan. Tanpa `--flavor`, pubspec
> `default-flavor: owner` membuat Flutter membangun aplikasi O&A.
>
> Windows tetap satu aplikasi (`posarus.exe`); flavor hanya memisahkan scheme +
> root build (`build/windows/x64/owner` dan `build/windows/x64/cw`).

> Android release builds require the appropriate signing configuration.

---

## Project Documentation

| Document | Description |
| :--- | :--- |
| **Architecture** (`docs/architecture.md`) | Application layers and data flow. |
| **Project rules** (`docs/rules.md`) | Business, security, and implementation rules. |
| **Database schema** (`docs/schema_v2.md`) | Primary source for the schema definition. |
| **Schema overview** | Explanation of the database schema. |
| **Acceptance tests** | Criteria for important workflows. |
| **Progress** (`docs/PROGRESS.md`) | Implementation status and verification notes. |
| **Roadmap** (`ROADMAP.md`) | Planned direction and quality gates. |

---

## Status and Limitations

Posarus is still in **alpha** and is not yet presented as production-ready. See `docs/PROGRESS.md` for the latest implementation status and verification results, and `ROADMAP.md` for planned work.

The following capabilities are **not included** in the current release:

- Cloud synchronization and multi-device support.
- LAN mode for multiple devices.
- Customer debt and returns workflows.
- Direct thermal receipt printing.
- QRIS integration with a payment provider.
- FIFO costing by batch.

Roadmap features may change based on testing, shop needs, and project decisions.
