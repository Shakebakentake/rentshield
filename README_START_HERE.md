# RentShield — Start Here

RentShield is a tenant-protection app that follows you through the whole rental journey:

**Hunt** (compare flats, check noise/sunlight/network, share a watermarked ID pack) →
**Sign** (catch scams and unfair clauses before you pay a token) →
**Live** (Day-1 photo evidence, repair paper-trail, flatmate money, rent-TDS & HRA) →
**Exit** (move-out comparison, deposit refund demand, flatmate handover).

It is **offline-first and private**: your IDs, agreements, photos and ledgers are stored only on
your device (Android/iPhone storage, or your browser's IndexedDB on the web). There is no login,
no cloud database and no tracking. The only network calls are ones you trigger yourself
(the network-speed check, opening WhatsApp, sharing a PDF).

> RentShield is an informational tool, not legal or tax advice.

---

## 1. One-time setup

You need **Flutter 3.47 or newer** and **Google Chrome**.

1. Install Flutter: <https://docs.flutter.dev/get-started/install>.
2. Open a terminal in this project folder and run:

```powershell
flutter pub get
```

3. Check everything is ready:

```powershell
flutter doctor
```

> **Windows tip:** if your Windows user folder name contains a space (e.g. `C:\Users\Jane Doe`), a
> few Flutter build steps break. If `flutter test` or `flutter run` fails with
> *"'C:\Users\Jane' is not recognized"*, keep the project **and** the Flutter SDK in folders without
> spaces (e.g. `C:\dev\rentshield` and `C:\dev\flutter`), or call Flutter through its 8.3 short path
> (find it with `cmd /c for %I in ("<path to flutter.bat>") do @echo %~sI`).
>
> Very deep folders can also hit Windows' 260-character path limit during `flutter build web`
> ("Could not write file ... ink_sparkle.frag.spirv"). Keep the project in a short path such as
> `C:\dev\rentshield`, or build to a short output folder: `flutter build web --release -o C:\rsweb`.

---

## 2. Run it in your web browser

```powershell
flutter run -d chrome
```

Chrome opens with RentShield. On the web, the microphone noise meter, compass and photo OCR are
replaced by manual entry, PDF text extraction and copy-paste — everything else works the same.

## 3. Run it on your Android phone

1. Install **Android Studio** (<https://developer.android.com/studio>) and open it once so it
   downloads the Android SDK. Then run `flutter doctor --android-licenses` and accept.
2. On the phone: *Settings → About phone →* tap **Build number** 7 times, then
   *Settings → Developer options →* turn on **USB debugging**.
3. Plug the phone in with a USB cable and allow the "USB debugging" prompt.
4. Check the phone is detected, then run:

```powershell
flutter devices
```

```powershell
flutter run
```

On the phone you get the live microphone dB meter, compass sunlight finder, GPS-stamped
evidence photos and offline OCR (English + Hindi/Devanagari).

---

## 4. Try every feature in 2 minutes (demo mode)

1. Open **Settings** (gear icon, top-right on phones / bottom of the side rail on desktop).
2. Tap **Load Demo Metro Tenancy**. This fills the app with a realistic Thane (Maharashtra) 2BHK
   tenancy and unlocks all premium exports so you can test them.
3. Walk through the tabs:

| Tab | What to try |
|---|---|
| **Home** | Stage progress bar, alerts (TDS Form 141 countdown, repairs, flatmate balance, renewal), quick actions. |
| **Hunt → Flat Audit** | Noise meter (live on phone, manual on web), compass sunlight finder, network ping, 12-point checklist, photo notes. |
| **Hunt → Compare** | Flats sorted by *true* monthly cost (rent + maintenance + brokerage spread + deposit opportunity cost + commute). Tap **Select & Move to Sign Stage**. |
| **Hunt → Passport** | Generate the masked, watermarked KYC PDF ("FOR FLAT VERIFICATION ONLY …") and share/download it. |
| **Sign → Pre-Token Check** | Owner ID vs electricity bill vs agreement name match (traffic lights) and the WhatsApp chat analyzer with a 1-tap confirmation message. |
| **Sign → Trap Scanner** | Red/Amber/Green clause scorecard with plain-English explanations and **Copy amendment** buttons. Switch the state (e.g. Maharashtra vs Uttar Pradesh) to see state rules change. |
| **Sign → Activate Lease** | Locks rent, deposit, notice period, state, landlord residency (Resident/NRI) and possession date. |
| **Live → Day-1 Inspection** | Room-by-room checklist with timestamped, GPS and SHA-256 stamped photos → **Day-1 Condition Report PDF**. |
| **Live → Repairs** | Log a defect with a photo and send a timestamped WhatsApp notice to the landlord. |
| **Live → Flatmates** | Roommates, Deposit Chain, monthly bill split by room size, appliance depreciation. |
| **Live → Rent & TDS** | UPI rent log, HRA receipt PDF pack, Section 393 TDS banner, Form 141 checklist, NRI landlord alert. |
| **Exit → Move-Out Compare** | Day-1 photo next to a new photo of the same angle; mark wear-and-tear vs damage. |
| **Exit → Deposit Refund** | Net refundable deposit and the formal **Deposit Refund Demand PDF** tailored to your state. |
| **Exit → Handover** | Mid-month flatmate replacement settlement PDF. |

To start fresh: **Settings → Erase all data on this device**.

---

## 5. Edit the legal rule files (no coding needed)

Two plain-text JSON files drive the legal logic. Edit them in any text editor (VS Code, Notepad++),
save, then restart the app (press `R` in the terminal running `flutter run`).

### `assets/data/agreement_traps.json` — clause traps

Each trap looks like this:

```json
{
  "id": "painting_fixed_deduction",
  "title": "Fixed painting charge deducted from deposit",
  "category": "deposit",
  "severity": "amber",
  "mode": "present",
  "patterns": ["paint(ing)?\\s+charges?.{0,40}(deduct|adjust)"],
  "states": ["*"],
  "explanation": "Plain-English reason this hurts the tenant.",
  "amendment": "Copy-paste replacement clause the tenant can propose."
}
```

- `severity`: `"red"` (serious) or `"amber"` (check/negotiate).
- `mode`: `"present"` = flag when the wording **is found**; `"absent"` = flag when a protective
  clause is **missing** (and show green when it is present); `"computed"` = special checks done in
  code (asymmetric notice, deposit above state cap, missing registration…). Only change the text of
  computed traps.
- `patterns`: regular expressions (case-insensitive). In JSON every backslash is written twice
  (`\\s` means "space").
- `states`: `["*"]` for everywhere, or state codes like `["MH", "UP"]`.

After editing, run the tests — they check every pattern still compiles and ids are unique:

```powershell
flutter test test/verification_and_clause_test.dart
```

### `assets/data/state_tenancy_rules.json` — state presets

One block per state (`MH`, `TN`, `UP`, `AP`, `AS`, `KA`, `DL`, `HR`, `GENERIC`). Useful fields:

| Field | Meaning |
|---|---|
| `depositCapMonths` | Max security deposit in months of rent (`null` = no cap). |
| `registration.rule` | `always`, `withinDays`, `above11Months` or `none`. |
| `registration.deadlineDays` | Days after signing to register (0 = at signing). |
| `rentRevisionNoticeDays` | Notice required before a rent hike. |
| `depositRefund.days` | Days after handover to refund (`0` = on handover, `null` = not fixed by law). |
| `demandCitation` | Legal basis sentence used in the Deposit Refund Demand PDF. |

> **Note:** the Tamil Nadu preset deliberately uses the 2-month MTA cap; the TN 2017 Act as
> originally notified allowed 3 months. Change `depositCapMonths` if your case needs it.

---

## 6. Publish the web app for free

```powershell
flutter build web --release
```

The finished site is in `build/web`. It is a static site (no server needed).

**Cloudflare Pages**
1. Sign in at <https://dash.cloudflare.com> → *Workers & Pages* → *Create* → *Pages* →
   **Upload assets**.
2. Name the project, drag the whole `build/web` folder in, click **Deploy**.
3. You get a free `https://<name>.pages.dev` address with HTTPS (needed for camera/microphone/GPS).

**Vercel**
1. Install the CLI once: `npm i -g vercel`
2. Deploy the folder:

```powershell
vercel deploy build/web --prod
```

Re-run `flutter build web --release` and re-upload whenever you change the app. Users' data stays
in their own browser and is not affected by updates.

---

## 7. Google Play Store checklist

1. **Unique app id** — change `applicationId` and `namespace` in `android/app/build.gradle.kts`
   from `com.rentshield.rentshield` to your own (e.g. `in.yourname.rentshield`).
2. **Target API** — already set: `compileSdk 36`, `targetSdk 36` (Android 16, required for new
   apps/updates), `minSdk 24`.
3. **Signing key** — create an upload key and configure `android/key.properties`
   (guide: <https://docs.flutter.dev/deployment/android#sign-the-app>). Never commit the key.
4. **Build the bundle**:

```powershell
flutter build appbundle --release
```

   Upload `build/app/outputs/bundle/release/app-release.aab` in Play Console.
5. **Permissions disclosure** (Play Console → App content):
   - *Microphone* (`RECORD_AUDIO`): measuring ambient noise during a flat visit; audio is processed
     live in memory and never recorded or uploaded.
   - *Camera*: evidence photos and ID scans stored on-device.
   - *Location* (foreground only, `ACCESS_FINE/COARSE_LOCATION`): GPS stamp on evidence photos.
     No background location.
6. **Data safety form**: "No data collected" and "No data shared" — everything stays on the device.
   Declare that users can delete all data in-app (Settings → Erase all data).
7. **Privacy policy URL** — required because the app requests sensitive permissions. Host a simple
   page (e.g. on your Cloudflare Pages site) stating the on-device-only model.
8. **Payments** — the Tenant Shield Pass / Annual Tax Shield purchase buttons are stubs. Before
   charging, integrate Google Play Billing (`in_app_purchase` package) in
   `lib/services/entitlement_service.dart` (`PlayBillingGateway`). Remove or hide the developer
   unlock switch in release builds.
9. **Content rating** questionnaire, **target audience** (18+), store listing, screenshots
   (phone + 7"/10" tablet), feature graphic.
10. **Testing track** — new personal developer accounts must run a closed test with at least
    12 testers for 14 days before production.

iOS (needs a Mac with Xcode): `cd ios && pod install`, then `flutter build ipa`. Minimum iOS is 16;
camera/microphone/location/photo usage texts are already in `ios/Runner/Info.plist`.

---

## 8. Check that everything still works

```powershell
flutter analyze
```

```powershell
flutter test
```

```powershell
flutter build web
```

Progress, test results and next steps are logged in `SPRINT_PROGRESS.md`.
