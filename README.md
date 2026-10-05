# LittleSteps: Child Vaccination Tracker

An offline-first Flutter Android app for parent-managed child vaccination schedules and local monitoring.

## What is in this workspace

- Flutter source under `lib/` with parent registration/login (registration captures the first child's name, birth date, and gender), merchant monitoring, child profiles, vaccination timelines, dose recording, card photos, PDF printing, and English/Hindi/Kannada translations for core parent and backup flows.
- SQLite storage on the device. Parent queries are scoped to the signed-in account. The app does not upload child records.
- Parent sessions persist securely between app launches. Parent profiles include optional allergy, doctor, and emergency-contact fields; the settings screen includes dark appearance and larger text controls.
- Parent settings can create password-encrypted `.vaxbackup` files or restore them using merge or confirmed replace. Backups omit passwords and device-specific paths; vaccination-card photos are encrypted into the backup and restored into app storage. Photo data is limited to 24 MB per backup (the complete encrypted file limit is 50 MB). A password of at least 8 characters is required; the app cannot recover a forgotten backup password.
- Parent PDF cards can be printed or shared. Merchant vaccination records can be exported as a CSV containing only the active search and status filter results. The CSV omits credentials and authentication data.
- Merchant child lists support age bands, and merchant screens explain that their view contains only records on this device.
- Schedule rules are loaded from `assets/data/vaccine_schedule.json` and seeded into the local database. Keep each vaccine item's explicit `id` stable when changing or reordering rules.
- On startup, schedule rules are reconciled against existing children: newly listed doses are added, pending due dates are refreshed, and completed vaccination records are preserved.
- Local reminders are scheduled for 3 days before, 1 day before, and the earliest recommended date. A dose with a configured age window stays upcoming through the latest recommended date. Android manifest/receiver setup is present; reminder delivery and restart restoration still require on-device verification.
- Schedule date calculation and bundled-schedule verification tests are in `test/`.

Legacy browser prototype files (`app.js`, `index.html`, `styles.css`, and related files) remain in the workspace but are not used by the Flutter Android app or included in its APK. To build and run the requested mobile app, follow only the Flutter instructions below; no browser server is required.

## Build environment

Install the Flutter SDK version used for the last verification (3.47.5), Android Studio with Android SDK Platform 35 or newer, Java 17 or newer, and an Android device or emulator. The Android host project is already included in `android/`; do not run `flutter create` over the existing app. From this folder:

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

To launch on a connected Android device or emulator, run `flutter run`. The manifest includes the local-notification receivers and boot permission. Verify notification permission prompts, scheduled delivery, and reboot restoration on a physical device before distribution.

## Merchant monitoring login

The local demonstration account used for the college demo is:

- Email: `merchant@vaxtrack.local`
- Password: `Admin@123`

For an isolated debug build, initialize that account with `--dart-define=MERCHANT_INIT_PASSWORD=...`. For a release APK, use `MERCHANT_INIT_PASSWORD_HASH` and `MERCHANT_INIT_PASSWORD_SALT` (Base64 PBKDF2-HMAC-SHA256 verifier and 16-byte salt) so the password is not compiled into the APK as plaintext. The submitted release APK has no debug login hint. The merchant area is a local, read-only monitoring view and is not a network service.

## Schedule and health information

The JSON records schedule sources, notes, and conditional applicability. The current NHM summary PDF omits fIPV-3, while the MoHFW Routine Immunization Manual and 2024–25 Annual Report include it at 9–11 months; the app records the dose with the 11-month upper age and explains the source difference. Programme timing and availability can change; caregivers should confirm dose timing and catch-up plans with a qualified health worker. Review `assets/data/vaccine_schedule.json` against the official MoHFW UIP and current IAP-ACVIP recommendations before each release.

Product-specific side-effect information varies by vaccine product. The detail screen lists the expected local BCG reaction from [WHO vaccine-safety guidance](https://www.who.int/groups/global-advisory-committee-on-vaccine-safety/topics/bcg-vaccines), in English, Hindi and Kannada, and gives a separate general, qualified summary of minor reactions reported after some other vaccinations. The general summary follows the [MoHFW Routine Immunization Manual for Health Workers](https://www.mohfw.gov.in/sites/default/files/Routine%20Immunization%20Manual%20For%20Health%20Workers.pdf); it does not claim those reactions apply to every vaccine. Caregivers should ask a health worker about the actual product used.

## Current build status

Latest submission verification is recorded by the readiness-check report. The release APK is built with release optimizations and a locally initialized merchant verifier; device installation and on-device flow verification depend on the connected Android device and are not inferred from automated tests.
