# Pharmacy App (Flutter)

Flutter app for Group 3 customer profiles, refills, prescriptions, Udhaar,
collections, and staff-assisted WhatsApp reminders. UI labels support Telugu and
English. Android, iOS, and web runner scaffolding is included.

## Toolchain

Verified with Flutter 3.47.7 and Dart 3.13.5. pubspec.yaml requires Dart SDK ^3.13.5.

## Setup

From `frontend/`:

```powershell
flutter pub get
flutter test
flutter run -d chrome
```

Set `API_BASE_URL` with `--dart-define` when the API is not at the local default.
Android grants Internet access in all builds and permits cleartext HTTP only in debug; release builds should use HTTPS.
Set `STORE_ID`, `USER_ID`, `STORE_NAME`, and `STORE_ROLE` for a development
session. The Flutter app's header-based development identity is not production
authentication; production requires the backend `StoreAccessProvider` integration.

## Reminder delivery

WhatsApp links open a message for staff to review and send. Staff confirmation is
recorded separately. The fake notification event screen is for local simulation;
it does not represent provider delivery. A real WhatsApp provider is not
configured by this module.
