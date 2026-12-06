# RentShield - Sprint Progress

Single Flutter codebase (Android / iOS 16+ / Web PWA). Offline-first, privacy-first.
Toolchain: Flutter 3.47.8 stable, Dart 3.13.7 (Windows host).

## Phase 0 - Scaffold & platform config  [DONE 2026-11-28]
- `flutter create` (android, ios, web), org `com.rentshield`.
- Dependencies resolved (exact requested majors exist on pub.dev): `hive_ce 2.24`, `hive_ce_flutter 2.5.x`,
  `pdf 3.13`, `printing 5.15`, `crypto 3.0`, `image 4.13`, `archive 4.7`, `intl 0.20`, `http 1.6`,
  `url_launcher 6.3`, `image_picker 1.2`, `file_picker 13.4`, `geolocator 14.1`, `noise_meter 6.0.0`,
  `google_mlkit_text_recognition 1.0.3`, `sensors_plus 7.1.1`.
- Android: `compileSdk 36`, `targetSdk 36`, `minSdk 24`; permissions INTERNET, RECORD_AUDIO, CAMERA,
  ACCESS_FINE/COARSE_LOCATION (+ optional hardware features); ML Kit Devanagari model dependency.
- iOS: deployment target 16.0 (Podfile + Xcode project), Devanagari ML Kit pod, privacy usage strings
  (microphone, camera, photo library, location, motion).
- Web: PWA manifest renamed/branded.
- Shared core: `lib/core/common/{pdf_kit,lease_terms,whatsapp,disclaimer}.dart`,
  `lib/core/rules/state_rule_engine.dart` + `assets/data/state_tenancy_rules.json`
  (MH, TN, UP, AP, AS, KA, DL, HR, GENERIC).
- Tests: `test/state_rule_engine_test.dart` - 5/5 passing.

### Environment notes
- The development machine's Windows user folder contains a space. Flutter's native-asset hook runner
  invokes `dart`/`cl.exe` unquoted, so `flutter test` fails from such a path. Workaround: invoke Flutter
  through its 8.3 short path, or keep the SDK and project in space-free folders. `hive_ce_flutter` is pinned `<2.6.0` because
  2.6.0 adds a Windows-only native zlib hook with the same issue (no functional loss on Android/iOS/Web).
- No Android SDK / Java on this machine -> `flutter build apk` cannot run here; Gradle config is verified
  statically.

## Phase 1 - Pure-Dart core engines  [DONE 2026-11-29]
Each engine: built by one engineer, then adversarially reviewed (regression test first, then fix).
| Engine | Files | Tests | Review fixes |
|---|---|---|---|
| True Monthly Cost & Flat Scorer | `lib/core/hunt/flat_scorer.dart` | 43 | 3 (NaN sensor crash, Rs.0 over-budget flag, mutable ranking) |
| Watermarked Tenant Passport | `lib/core/passport/passport_watermark_service.dart` | 48 | 4 (alpha-channel colour leak, watermark vanishing on transparency, ICC metadata leak, 2.3x memory) |
| Scam Verifier / WhatsApp Auditor / Trap Scanner | `lib/core/sign/verification_and_clause_engine.dart`, `lib/core/common/pdf_text_extractor.dart`, `assets/data/agreement_traps.json` | 78 | 17 (sibling-name false matches, notice period credited to wrong party, negated clauses flagged, lakh float error, ...) |
| Evidence Vault + Deposit Refund | `lib/core/vault/evidence_service.dart`, `lib/core/exit/deposit_refund_engine.dart` | 69 | 13 (canonical-payload delimiter injection, PDF hang on tall rows, locale-dependent digits, ...) |
| Shared-Flat Deposit Chain & Handover | `lib/core/shared_flat/handover_ledger.dart` | 64 | 3 (negative paise share, NaN crashes) |
| Rent-TDS (Sec 393) & HRA | `lib/core/tax/rent_tds_engine.dart`, `lib/core/tax/hra_receipt_pdf.dart` | 54 | 6 (part-month threshold, Form 141 date after late deduction, Form 121 without PAN, ...) |
| Cross-engine | `test/pdf_export_test.dart`, `test/core_purity_test.dart` | 9 | - |
- Total: **370 tests passing**, `flutter analyze lib/core test`: **0 issues**.
- `core_purity_test` fails the build if `lib/core` imports Flutter/dart:io, or if `lib/` imports dart:io outside `*_mobile.dart`/`*_io.dart`.
- Confirmed decisions: TN deposit cap 2 months; late-deposit interest counted from deduction date.
- Engine API reference: `docs/ENGINE_API.md`.
- App foundation written: Hive `LocalStore`, `SensorService`/`OcrService` (conditional imports), `MediaService`,
  `ShareService`, `EntitlementService` (Free / Tenant Shield Pass / Annual Tax Shield + dev unlock + Play/Razorpay stubs),
  M3 theme, responsive shell (NavigationBar < 840px, NavigationRail >= 840px).

## Phase 2 - Lifecycle UI  [DONE 2026-11-29]
- State layer: `lib/state/{hunt,sign,evidence,ledger,tax,exit}_controller.dart` in `AppState`; "Load Demo Metro
  Tenancy" fills every module (~160 ms). API: `docs/STATE_API.md`.
- **Home**: Active Stage stepper + progress, Lifecycle Switcher, lease card, critical alerts (TDS Form 141 countdown,
  overdue repairs, flatmate balance, renewal, registration, refund due), 11 quick actions, fresh-install welcome.
- **Settings**: Load Demo Metro Tenancy, theme, default state preset, plans (Free / Tenant Shield Pass / Annual Tax
  Shield) with stub gateways, developer unlock, on-device storage usage, erase all data, full disclaimer.
- **Hunt**: Flat Audit (live dB gauge / manual on web, compass sunlight finder / manual on web, latency ping,
  12-point checklist, photo notes, live score), Compare (sorted by true monthly cost, best value, Select & Move to
  Sign), Passport (profile, purpose, ID upload, draggable mask box, watermark preview, KYC PDF).
- **Sign**: Pre-Token Check (capture/upload/OCR/paste, owner/bill/agreement traffic lights, payee check, WhatsApp
  chat analyzer + 1-tap confirmation), Trap Scanner (state preset, score, R/A/G filters, explanations, amendment
  WhatsApp messages, deposit-cap & registration card), Activate Lease (validated form, NRI warning).
- **Live**: Day-1 Inspection (8 rooms, checklists, GPS + SHA-256 stamped photos with Verify, meters, PDF), Repairs
  (tickets, state machine, timestamped WhatsApp notice + follow-up), Flatmates (roster, settle-up, Deposit Chain
  bar, bill splitter with occupancy days, depreciation sliders, handover planner), Rent & TDS (Section 393 banner,
  NRI alert, profile/actuals, Form 141 checklist, UPI rent log, HRA receipt PDFs).
- **Exit**: Move-Out Compare (Day-1 vs same-angle photo, verdicts, closing meters), Deposit Refund (net refundable,
  deductions, disputed excluded, state-tailored demand PDF + WhatsApp), Handover (settlement summary + PDF).
- Integration fixes: Sign could not re-activate once any lease existed; selecting a different flat kept the old
  flat's lease draft. Added dashboard Flatmate handover tile; shortened Exit export label.

## Phase 3 - Tests & build verification  [DONE 2026-11-29]
| Check | Result |
|---|---|
| `flutter analyze` (whole project) | **No issues found** |
| `flutter test` | **432 passing, 0 failing** |
| `flutter build web --release` | **Built** (`build/web`, 43 MB incl. CanvasKit) |
| Android config (`test/platform_config_test.dart`) | compileSdk 36, targetSdk 36, minSdk 24, foreground-only permissions, Devanagari model - **pass** |
| `flutter build apk --debug` | **Not run** - no Android SDK/Java on this machine |
- `test/widget_test.dart`: full Hunt -> Sign -> Live -> Exit flow at 390x844 (NavigationBar) and 1440x900
  (NavigationRail), demo data, no RenderFlex overflow after every pump. Feature tests also cover 320x640.
- Manual browser check of the release build: demo load, dashboard alerts, Trap Scanner, mobile layout, IndexedDB
  persistence across reload.
- Web build note: in a deeply nested folder one shader path hits Windows' 260-char limit, so the build was run
  with `-o <short temp folder>` and copied to `build/web`. A short project path avoids this.

## Phase 4 - Non-coder guide  [DONE 2026-11-29]
- `README_START_HERE.md`: run on web/Android, demo walkthrough per tab, editing the two JSON rule files, Cloudflare
  Pages / Vercel deployment, Google Play checklist (Android 16 target, permission disclosures, data safety).

## Next steps
1. Install Android Studio + SDK, then `flutter build apk --debug` and test on a real phone (mic dB, compass, GPS, ML Kit OCR).
2. Wire real payments (`in_app_purchase` for Play/App Store, Razorpay/Stripe for web) in `entitlement_service.dart`; hide developer unlock in release.
3. Optional at-rest encryption of Hive boxes with a key in `flutter_secure_storage`.
4. Known UI gaps: no edit/delete for sealed photos or tickets, no reimbursement-entry screen, no rent-hike editor, Form 141 ticks not persisted, score weights read-only.
5. Have a lawyer/CA review `agreement_traps.json`, `state_tenancy_rules.json` and the TDS wording before public launch.
