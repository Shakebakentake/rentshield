# RentShield

**Offline-first, privacy-first tenant protection for the whole renting journey — Hunt → Sign → Live → Exit.**
One Flutter codebase for **Android**, **iOS (16+)** and the **Web (installable PWA)**.

![RentShield dashboard](docs/screenshots/01-home-dashboard.png)

RentShield helps tenants compare flats on their *true* cost, avoid token scams and unfair agreement
clauses, keep tamper-evident move-in evidence, split flat expenses fairly, stay compliant with India's
rent-TDS rules, and get their security deposit back.

- **No login, no cloud, no tracking, no API keys.** IDs, agreements, photos and ledgers stay on the device
  (Hive storage on Android/iOS, IndexedDB in the browser).
- The only network calls are ones the user triggers: the network-speed check, opening WhatsApp, sharing a PDF.

> **Disclaimer:** RentShield is an informational tool, not legal or tax advice. Laws change and vary by state;
> verify with the current Act and a qualified advocate or Chartered Accountant before acting.

---

## Contents

1. [Features](#features)
2. [Screenshots](#screenshots)
3. [Installation](#installation)
4. [Running the app](#running-the-app)
5. [Try everything with the demo tenancy](#try-everything-with-the-demo-tenancy)
6. [Examples](#examples)
7. [Customising the legal rules (JSON)](#customising-the-legal-rules-json)
8. [Testing and quality checks](#testing-and-quality-checks)
9. [Building for release](#building-for-release)
10. [Deploying the web app for free](#deploying-the-web-app-for-free)
11. [Publishing to Google Play](#publishing-to-google-play)
12. [Project structure](#project-structure)
13. [Architecture](#architecture)
14. [Command reference](#command-reference)
15. [Troubleshooting](#troubleshooting)
16. [Roadmap](#roadmap)
17. [Contributing](#contributing)
18. [License](#license)

---

## Features

### Stage 1 — Hunt
| Feature | What it does |
|---|---|
| **True Monthly Cost** | Rent + society maintenance + brokerage spread over the lease + monthly opportunity cost of the deposit (default 7% p.a.) + commute estimate. |
| **Flat Score (0–100)** | Weighted score from ambient noise, network latency/speed, sunlight orientation, a 12-point physical inspection and cost efficiency. |
| **Live Flat-Viewing Audit** | Microphone dB meter (Quiet/Moderate/Loud), compass sunlight finder, network ping, inspection toggles (water pressure, seepage, geyser, exhaust, lift, power backup, mobile signal, guest rules, locks, electrical safety, pests, parking) and photo notes. On web, noise and direction are entered manually. |
| **Flat Comparison Matrix** | Side-by-side cards sorted by true monthly cost, "Best value" badge, one tap to move a flat to the Sign stage. |
| **Tenant Passport Vault** | Masks the first 8 Aadhaar digits (burned into the pixels, not just covered), adds a diagonal repeating watermark — *"FOR FLAT VERIFICATION ONLY — [Flat] — VALID UNTIL [Date] — DO NOT REUSE"* — strips photo metadata and exports a "Verified Renter Card + Watermarked KYC Pack" PDF. |

### Stage 2 — Sign
| Feature | What it does |
|---|---|
| **Pre-Token Safety Checklist** | Reads the owner's ID, electricity/utility bill and draft agreement/e-stamp (OCR on phones, PDF text on web, or paste) and cross-checks owner names (fuzzy matching with initials and honorifics), flat/tower numbers, PIN codes and the bank payee name. Traffic-light result. |
| **WhatsApp Chat Deal-Breaker Auditor** | Flags token payments without refund terms, "non-refundable" tokens, missing possession dates, verbal repair promises, vague brokerage triggers, pay-to-someone-else requests and pressure tactics. Generates a polite confirmation message that locks every term in writing. |
| **Agreement Trap Scanner** | 44 clause checks (one-sided lock-in, asymmetric notice, fixed painting/cleaning deductions, missing refund timeline, mid-term rent hikes, utility cut-off threats, missing registration, deposit above the state cap, …) with Red/Amber/Green badges, plain-English explanations and copy-paste amendment messages. |
| **State-aware rules** | Maharashtra (MRCA 1999, Section 55 mandatory registration, no deposit cap); Model Tenancy Act states Tamil Nadu, Uttar Pradesh, Andhra Pradesh, Assam (2-month deposit cap, 60-day registration); Karnataka; Delhi-NCR; Haryana; and a Generic/International preset. |
| **Activate Lease** | Locks rent, deposit, notice periods, state, landlord residency (Resident/NRI) and possession date into the Live stage. |

### Stage 3 — Live
| Feature | What it does |
|---|---|
| **Day-1 Move-In Inspection** | Room-by-room checklist (Living Room, Kitchen, Bedrooms, Bathrooms, Balcony, Utility Meters). Every photo and meter reading is sealed with a UTC timestamp, GPS and a SHA-256 digest that anyone can re-verify. Exports a Day-1 Condition Report PDF with tenant and landlord acknowledgement blocks. |
| **Repair Paper Trail** | Dated maintenance tickets with photos, status history, SLA/overdue tracking and one-tap timestamped WhatsApp notices and follow-ups to the landlord. |
| **Shared-Flat Ledger** | Roommate roster, room-size weighted bill splitting with mid-month occupancy, a **Deposit Chain** showing who owns which part of the deposit held by the landlord, settle-up transfers, and appliance buy-out values with straight-line depreciation sliders. |
| **Rent-TDS & HRA Shield** | India tax year 2026-27 (Income-tax Act, 2025): Section 393(1) 2% TDS when monthly rent exceeds ₹50,000 (exactly ₹50,000 does not trigger), 20% without landlord PAN under Section 397(2) capped at the final month's rent, joint owners/co-tenants, Form 121, Form 141 (30-day) and Form No. 132 (15-day) deadlines, late interest (1%/1.5% per month). NRI landlords under Section 393(2): first-rupee TDS, TAN required, 30% + surcharge + 4% cess. UPI rent log and monthly/quarterly HRA receipt PDFs. |

### Stage 4 — Exit
| Feature | What it does |
|---|---|
| **Move-Out Comparator** | Each Day-1 photo next to a new photo of the same angle; mark normal wear-and-tear, damage, unchanged or improved. Closing meter readings with units consumed. |
| **Deposit Refund & Demand Kit** | Net refundable = deposit − unpaid rent − unpaid utilities − agreed deductions (disputed claims listed but not deducted). Exports a formal Move-Out Inspection & Deposit Refund Demand PDF citing the selected state's framework. |
| **Flatmate Handover Settlement** | Mid-month pro-rata rent and utilities, deposit buy-in and appliance buy-outs, exported as a signable Flatmate Exit & Settlement PDF. |

### Across the app
- Unified dashboard with stage progress, lifecycle switcher, critical alerts (lease renewal, TDS Form 141 countdown,
  pending repairs, unsettled flatmate balance, registration, refund due) and quick actions.
- Material 3 light/dark themes; bottom navigation on phones (< 840 px), side navigation rail on tablets/desktop/web (≥ 840 px).
- Plans: Free, per-lease **Tenant Shield Pass** and **Annual Tax Shield**, isolated in one `EntitlementService`
  with a developer unlock switch and stubs for Google Play Billing and Razorpay/Stripe (no real charges).

---

## Screenshots

| Home dashboard | Flat audit | Flat comparison |
|---|---|---|
| ![Home](docs/screenshots/01-home-dashboard.png) | ![Flat audit](docs/screenshots/02-hunt-flat-audit.png) | ![Compare](docs/screenshots/03-hunt-compare.png) |

| Tenant passport | Pre-token check | Agreement trap scanner |
|---|---|---|
| ![Passport](docs/screenshots/04-hunt-passport.png) | ![Pre-token check](docs/screenshots/05-sign-pre-token-check.png) | ![Trap scanner](docs/screenshots/06-sign-trap-scanner.png) |

| Day-1 inspection | Repairs | Flatmates & deposit chain |
|---|---|---|
| ![Day-1](docs/screenshots/07-live-day1-inspection.png) | ![Repairs](docs/screenshots/08-live-repairs.png) | ![Flatmates](docs/screenshots/09-live-flatmates.png) |

| Rent & TDS | Move-out compare | Deposit refund |
|---|---|---|
| ![Rent & TDS](docs/screenshots/10-live-rent-tds.png) | ![Move-out](docs/screenshots/11-exit-move-out-compare.png) | ![Deposit refund](docs/screenshots/12-exit-deposit-refund.png) |

| Flatmate handover | Settings |
|---|---|
| ![Handover](docs/screenshots/13-exit-handover.png) | ![Settings](docs/screenshots/14-settings.png) |

**Phone layout**

| Home | Compare | Trap scanner | Rent & TDS | Deposit refund |
|---|---|---|---|---|
| ![m1](docs/screenshots/m1-home.png) | ![m2](docs/screenshots/m2-hunt-compare.png) | ![m3](docs/screenshots/m3-sign-trap-scanner.png) | ![m4](docs/screenshots/m4-live-rent-tds.png) | ![m5](docs/screenshots/m5-exit-deposit-refund.png) |

---

## Installation

### 1. Install the tools

| Tool | Needed for | Get it |
|---|---|---|
| **Git** | Downloading the code | <https://git-scm.com/downloads> |
| **Flutter SDK 3.47+** (includes Dart 3.13+) | Everything | <https://docs.flutter.dev/get-started/install> |
| **Google Chrome** | Running the web version | <https://www.google.com/chrome/> |
| **Android Studio** (Android SDK + JDK 17) | Android phone / APK / Play Store | <https://developer.android.com/studio> |
| **Xcode + CocoaPods** (macOS only) | iPhone / App Store | Mac App Store, then `sudo gem install cocoapods` |

**Windows (PowerShell)** — one option using winget:

```powershell
winget install --id Git.Git -e
winget install --id Google.Chrome -e
winget install --id Google.AndroidStudio -e
```

Then download the Flutter SDK zip from the Flutter install page, extract it to a folder **without spaces**
(for example `C:\dev\flutter`) and add `C:\dev\flutter\bin` to your `PATH`.

**macOS** (Homebrew):

```bash
brew install --cask flutter android-studio google-chrome
sudo gem install cocoapods
```

**Linux** (Ubuntu):

```bash
sudo snap install flutter --classic
sudo snap install android-studio --classic
```

### 2. Finish Android setup (only for Android builds)

Open Android Studio once and let it install the Android SDK, then:

```bash
flutter doctor --android-licenses
```

### 3. Check your setup

```bash
flutter --version
flutter doctor
```

Everything you plan to use (Chrome, Android toolchain, Xcode) should show a green tick.

### 4. Get the code

```bash
git clone https://github.com/<your-username>/rentshield.git
cd rentshield
flutter pub get
```

---

## Running the app

### In the browser (fastest)

```bash
flutter run -d chrome
```

### On an Android phone

1. On the phone: **Settings → About phone →** tap **Build number** 7 times, then
   **Settings → Developer options →** enable **USB debugging**.
2. Connect the phone by USB and accept the debugging prompt.
3. Run:

```bash
flutter devices
flutter run
```

If several devices are connected, pick one: `flutter run -d <device-id>`.

### On an Android emulator

```bash
flutter emulators
flutter emulators --launch <emulator-id>
flutter run
```

### On an iPhone or iOS simulator (macOS)

```bash
cd ios && pod install && cd ..
open -a Simulator
flutter run
```

### What differs by platform

| Capability | Android / iOS | Web |
|---|---|---|
| Ambient noise | Live microphone dB meter | Manual dB entry |
| Sunlight direction | Live compass | Manual direction picker |
| Document OCR | Offline ML Kit (English + Hindi/Devanagari) | PDF text extraction or paste |
| Evidence photos | Camera + GPS stamp | File upload / phone camera + browser location |
| Storage | Hive on device | IndexedDB in the browser |

---

## Try everything with the demo tenancy

1. Open **Settings** (gear icon — top-right on phones, bottom of the side rail on desktop).
2. Tap **Load Demo Metro Tenancy**. This loads a realistic Thane (Maharashtra) 2BHK tenancy and turns on the
   developer unlock so every PDF export can be tested.
3. Walk through the tabs:

| Tab → Section | What to try |
|---|---|
| **Home** | Stage progress, alerts (overdue repair, flatmates owe you ₹4,472, TDS ₹11,440 due), quick actions. |
| **Hunt → Flat Audit** | Start the noise meter, save the facing direction, run the network check, toggle inspection items. |
| **Hunt → Compare** | Three flats sorted by true monthly cost; **Select & Move to Sign Stage**. |
| **Hunt → Passport** | Adjust the Aadhaar mask box and **Generate KYC Pack PDF**. |
| **Sign → Pre-Token Check** | Owner name matches across ID, bill and agreement; chat analyzer flags a token without refund terms. |
| **Sign → Trap Scanner** | 6 red / 3 amber clauses; switch the state to Uttar Pradesh to see the 2-month deposit cap kick in. |
| **Sign → Activate Lease** | Review the locked terms; try switching the landlord to NRI. |
| **Live → Day-1 Inspection** | 8 rooms recorded; tap a photo and **Verify** its SHA-256 seal; export the Day-1 PDF. |
| **Live → Repairs** | Open the overdue seepage ticket and send the WhatsApp notice. |
| **Live → Flatmates** | Deposit Chain, bill split by room size, depreciation sliders, Rohan → Ishaan handover. |
| **Live → Rent & TDS** | Section 393 banner, Form 141 checklist, rent log, HRA receipt PDF pack. |
| **Exit → Move-Out Compare** | Day-1 vs move-out photos with verdicts; closing meter readings. |
| **Exit → Deposit Refund** | Net refundable ₹1,53,040 (₹52,000 painting charge disputed, not deducted); export the demand PDF. |
| **Exit → Handover** | Flatmate settlement and PDF. |

To start fresh: **Settings → Erase all data on this device**.

---

## Examples

### True monthly cost

| Input | Value |
|---|---|
| Base rent | ₹40,000 |
| Society maintenance | ₹3,000 |
| Brokerage ₹40,000 over 11 months | ₹3,636.36 |
| Deposit ₹2,00,000 at 7% p.a. opportunity cost | ₹1,166.67 |
| Commute | ₹2,500 |
| **True monthly cost** | **₹50,303.03** |

In code:

```dart
import 'package:rentshield/core/hunt/flat_scorer.dart';

final cost = TrueMonthlyCost.of(CostInputs(
  baseRent: 40000,
  maintenance: 3000,
  brokerage: 40000,
  leaseMonths: 11,
  securityDeposit: 200000,
  annualYieldPct: 7,
  monthlyCommute: 2500,
));
print(cost.total.toStringAsFixed(2)); // 50303.03
```

### Rent-TDS (resident landlord, tax year 2026-27)

| Scenario | Result |
|---|---|
| Rent exactly ₹50,000 × 12 | No TDS (threshold is *more than* ₹50,000) |
| Rent ₹50,001 × 12 | 2% of ₹6,00,012 ≈ ₹12,000, deducted once from March rent |
| ₹45,000 Apr–Sep, ₹55,000 Oct–Mar | 2% on ₹3,30,000 = ₹6,600 (or ₹12,000 with the conservative toggle) |
| ₹60,000 × 12, landlord has no PAN | 20% = ₹1,44,000, capped at the final month's rent → ₹60,000 |
| Tenancy Apr–Sep 2026 at ₹60,000 | Deduct from September rent; Form 141 by 30 Oct 2026; Form No. 132 by 14 Nov 2026 |
| Demo: ₹52,000 May 2026–Mar 2027 | 2% × ₹5,72,000 = ₹11,440; Form 141 due 30 Apr 2027 |
| NRI landlord, ₹20,000/month | TDS from the first rupee at 31.2% (30% + 4% cess, plus surcharge if applicable); TAN required |

### Deposit refund (demo)

| Line | Amount |
|---|---|
| Security deposit | ₹1,56,000 |
| Unpaid electricity bill (March 2027) | − ₹2,960 |
| Disputed painting charge (listed, **not** deducted) | ₹52,000 |
| **Net refundable** | **₹1,53,040** |

### Agreement trap (from `assets/data/agreement_traps.json`)

```json
{
  "id": "painting_deduction_fixed",
  "title": "Fixed painting charge deducted from deposit",
  "category": "deposit",
  "severity": "red",
  "mode": "present",
  "patterns": ["\\bdeduct[a-z]*\\b[^.;]{0,100}\\bpaint"],
  "unless": ["\\bpaint[a-z]*\\b[^.;]{0,80}\\bactual\\s+(?:cost|bills?|expenses?)"],
  "states": ["*"],
  "explanation": "A fixed painting charge (often one month's rent) is taken from your deposit whatever condition you leave the flat in. Repainting after normal use is the owner's upkeep cost, not damage.",
  "amendment": "No fixed or lump-sum painting charge shall be deducted from the security deposit. Repainting due to normal wear and tear shall be at the Licensor's cost; the Licensee shall bear painting cost only for damage beyond normal wear and tear, at actual cost supported by bills."
}
```

### Evidence integrity

Every evidence photo stores the SHA-256 of the image and a second SHA-256 over a canonical record
(version, kind, room, title, UTC timestamp to the millisecond, GPS to 6 decimals, photo hash, meter values).
The Day-1 report prints both, so anyone can recompute them later and prove the photo and its time/place
were not changed.

---

## Customising the legal rules (JSON)

Two plain JSON files drive the legal logic; no Dart changes are needed. Restart the app after editing
(press `R` in the terminal running `flutter run`).

### `assets/data/agreement_traps.json`

| Field | Meaning |
|---|---|
| `id` | Unique id (tests check uniqueness) |
| `severity` | `red` (serious) or `amber` (check/negotiate) |
| `mode` | `present` = flag when wording is found; `absent` = flag when a protective clause is missing (shown green when present); `computed` = calculated in code (asymmetric notice, deposit cap, registration) — only edit its text |
| `patterns` | Case-insensitive regular expressions (escape backslashes as `\\` in JSON) |
| `unless` | Patterns that cancel the flag when found near the match |
| `states` | `["*"]` for all states or codes like `["MH", "UP"]` |
| `explanation` / `amendment` | Plain-English reason and the replacement clause text |

### `assets/data/state_tenancy_rules.json`

| Field | Meaning |
|---|---|
| `depositCapMonths` | Maximum residential deposit in months of rent (`null` = no cap) |
| `registration.rule` | `always`, `withinDays`, `above11Months` or `none` |
| `registration.deadlineDays` | Days after signing to register (0 = at signing) |
| `rentRevisionNoticeDays` | Notice required before a rent hike |
| `depositRefund.days` | Refund deadline after handover (`0` = on handover, `null` = not fixed by law) |
| `demandCitation` | Legal-basis sentence used in the refund demand PDF |

Validate your edits:

```bash
flutter test test/verification_and_clause_test.dart test/state_rule_engine_test.dart
```

---

## Testing and quality checks

```bash
flutter analyze                     # static analysis, expected: "No issues found!"
flutter test                        # full suite (430+ tests)
flutter test test/rent_tds_engine_test.dart   # a single file
flutter test --name "Form 141"      # tests whose name matches
flutter test --coverage             # writes coverage/lcov.info
```

| Test file | Covers |
|---|---|
| `flat_scorer_test.dart` | True monthly cost, sub-scores, weighting, ranking |
| `passport_watermark_test.dart` | Aadhaar/PAN validation, redaction burned into pixels, watermark, metadata stripping |
| `verification_and_clause_test.dart` | Owner/flat cross-check, WhatsApp flags, trap scanner for Maharashtra vs MTA states |
| `rent_tds_engine_test.dart` | ₹50,000 boundary, mid-year hike, missing PAN cap, early exit, NRI, Form 141/132 dates, interest |
| `handover_ledger_test.dart` | Deposit chain, pro-rata days, depreciation, settle-up |
| `evidence_service_test.dart`, `deposit_refund_engine_test.dart` | SHA-256 sealing, tickets, refund maths, state due dates |
| `pdf_export_test.dart` | Every PDF generates valid bytes |
| `core_purity_test.dart` | `lib/core` stays pure Dart (no Flutter, no `dart:io`) |
| `platform_config_test.dart` | Android SDK 36/36/24, permissions, iOS 16 settings |
| `state_controllers_test.dart` | Demo data, persistence round-trip, alerts |
| `widget_test.dart`, `test/features/*` | Full Hunt → Sign → Live → Exit flow at 390×844 and 1440×900 with no layout overflow |

---

## Building for release

```bash
# Web (output: build/web)
flutter build web --release

# Android APK for direct install (output: build/app/outputs/flutter-apk/app-release.apk)
flutter build apk --release

# Smaller per-CPU APKs
flutter build apk --release --split-per-abi

# Android App Bundle for Google Play (output: build/app/outputs/bundle/release/app-release.aab)
flutter build appbundle --release

# iOS (macOS only)
cd ios && pod install && cd ..
flutter build ipa --release
```

Preview the web build locally:

```bash
cd build/web
python -m http.server 8080
# open http://localhost:8080
```

---

## Deploying the web app for free

The web build is a static site — no server or database needed. HTTPS is required for camera, microphone and
location, and both hosts below provide it.

**Cloudflare Pages**

```bash
flutter build web --release
npx wrangler pages deploy build/web --project-name rentshield
```

Or in the Cloudflare dashboard: *Workers & Pages → Create → Pages → Upload assets* and drop the `build/web` folder.

**Vercel**

```bash
npm i -g vercel
flutter build web --release
vercel deploy build/web --prod
```

---

## Publishing to Google Play

1. Change `applicationId` and `namespace` in `android/app/build.gradle.kts` to your own (e.g. `com.yourname.rentshield`).
2. Already set: `compileSdk 36`, `targetSdk 36` (Android 16), `minSdk 24`.
3. Create an upload key and `android/key.properties` (never commit them):

```bash
keytool -genkey -v -keystore upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

   See <https://docs.flutter.dev/deployment/android#sign-the-app>.
4. Bump `version:` in `pubspec.yaml`, then `flutter build appbundle --release` and upload the `.aab`.
5. **Permission declarations:** microphone (ambient noise, processed in memory, never recorded), camera
   (evidence photos and ID scans kept on device), location — foreground only (GPS stamp on evidence).
6. **Data safety:** no data collected, no data shared; users can erase all data in Settings.
7. Add a privacy policy URL, content rating, target audience, store listing and screenshots (you can reuse
   `docs/screenshots`).
8. Before charging money, replace the `PlayBillingGateway` stub in `lib/services/entitlement_service.dart` with
   Google Play Billing (`in_app_purchase` package) and hide the developer unlock in release builds.

A step-by-step, plain-English version of the run, deploy and Play Store steps is in
[README_START_HERE.md](README_START_HERE.md).

---

## Project structure

```
rentshield/
├── assets/data/
│   ├── agreement_traps.json        # 44 clause traps (editable)
│   └── state_tenancy_rules.json    # state presets (editable)
├── lib/
│   ├── core/                       # pure-Dart engines, no Flutter / dart:io
│   │   ├── common/                 # PDF kit, lease terms, WhatsApp links, PDF text extractor
│   │   ├── hunt/flat_scorer.dart
│   │   ├── passport/passport_watermark_service.dart
│   │   ├── sign/verification_and_clause_engine.dart
│   │   ├── vault/evidence_service.dart
│   │   ├── exit/deposit_refund_engine.dart
│   │   ├── shared_flat/handover_ledger.dart
│   │   ├── tax/rent_tds_engine.dart, hra_receipt_pdf.dart
│   │   └── rules/state_rule_engine.dart
│   ├── data/local_store.dart       # Hive / in-memory storage
│   ├── services/                   # sensors, OCR, media, share, entitlements (+ _mobile/_web variants)
│   ├── state/                      # feature controllers, demo data, navigation
│   ├── features/                   # dashboard, settings, hunt, sign, live, exit screens
│   ├── ui/                         # theme, responsive shell, shared widgets
│   ├── app.dart
│   └── main.dart
├── test/                           # unit, PDF, purity, config and widget tests
├── docs/                           # ENGINE_API.md, STATE_API.md, screenshots/
├── android/  ios/  web/
├── README_START_HERE.md            # plain-English guide
├── SPRINT_PROGRESS.md              # build log and known gaps
└── LICENSE
```

## Architecture

- **Pure-Dart core.** All calculations, PDF generation, hashing and image redaction live in `lib/core` and run
  identically on Android, iOS and the web. A test fails the build if Flutter or `dart:io` is imported there.
- **Platform-safe services.** Mobile-only plugins (`noise_meter`, `google_mlkit_text_recognition`,
  `sensors_plus`) sit behind `SensorService` and `OcrService`. Conditional imports pick the mobile
  implementation on Android/iOS and a manual-entry/PDF fallback on web, so the web build never compiles
  mobile-only code.
- **Local-first state.** Each feature controller persists one JSON document plus binary blobs through
  `LocalStore` (Hive on device, IndexedDB on web). No backend.
- **PDFs in memory.** Every report is a `Uint8List` built with the `pdf` package and shared through the native
  share sheet (mobile) or downloaded (web).
- **Monetization boundary.** All feature gating goes through `EntitlementService.can(feature)`.

Detailed APIs: [docs/ENGINE_API.md](docs/ENGINE_API.md) and [docs/STATE_API.md](docs/STATE_API.md).

---

## Command reference

| Task | Command |
|---|---|
| Install dependencies | `flutter pub get` |
| Check environment | `flutter doctor` |
| Accept Android licences | `flutter doctor --android-licenses` |
| List devices | `flutter devices` |
| Run in Chrome | `flutter run -d chrome` |
| Run on phone/emulator | `flutter run` / `flutter run -d <device-id>` |
| Run in release mode | `flutter run --release` |
| Hot reload / hot restart (while running) | press `r` / `R` |
| Static analysis | `flutter analyze` |
| All tests | `flutter test` |
| Format code | `dart format lib test` |
| Check outdated packages | `flutter pub outdated` |
| Build web | `flutter build web --release` |
| Build APK | `flutter build apk --release` |
| Build Play bundle | `flutter build appbundle --release` |
| Build iOS | `flutter build ipa --release` |
| Install iOS pods | `cd ios && pod install` |
| Clean build files | `flutter clean && flutter pub get` |

---

## Troubleshooting

| Problem | Fix |
|---|---|
| `flutter` is not recognized | Add the Flutter `bin` folder to `PATH` and open a new terminal. |
| `'C:\Users\Jane' is not recognized` during `flutter test`/`run` (Windows) | Your user folder has a space. Keep the project **and** the Flutter SDK in folders without spaces (e.g. `C:\dev\rentshield`, `C:\dev\flutter`). |
| `Could not write file ... ink_sparkle.frag.spirv` during `flutter build web` (Windows) | The path is longer than 260 characters. Move the project to a short path or build with `flutter build web --release -o C:\rsweb`. |
| Android build says SDK not found | Install Android Studio, open it once, then run `flutter doctor --android-licenses`. |
| Noise meter or compass missing on web | Expected — browsers don't expose those sensors; use the manual inputs. |
| Camera/microphone/location blocked on a deployed web app | The site must be served over HTTPS and the user must allow the permission. |
| OCR returns nothing for a PDF | It is a scanned PDF without a text layer; photograph the page on a phone or paste the text. |
| Data disappeared on web | Browser storage was cleared or a private window was used; data lives only in that browser. |

---

## Roadmap

- Test on real devices (microphone dB, compass, GPS, ML Kit OCR) and publish to Google Play.
- Real payments (Google Play Billing, Razorpay/Stripe) behind the existing `EntitlementService`.
- Optional encryption of local storage with a key in the platform keystore.
- Edit/delete for sealed photos and repair tickets, a flatmate reimbursement screen, a rent-hike editor.
- More states and countries in `state_tenancy_rules.json`, reviewed by local lawyers.

## Contributing

Issues and pull requests are welcome — especially corrections to the legal rule files from people who know
their state's tenancy law.

1. Fork the repository and create a branch: `git checkout -b my-change`
2. Make your change and add tests.
3. Run `flutter analyze` and `flutter test` — both must pass.
4. Open a pull request describing the change.

Please keep `lib/core/` free of Flutter and `dart:io` imports.

## License

Released under the [MIT License](LICENSE).

Third-party packages keep their own licences (MIT, BSD-3-Clause or Apache-2.0). On Android and iOS the Google
ML Kit text-recognition models are downloaded at build time under Google's ML Kit terms.
