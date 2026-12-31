# Tsumige for Android

The Tsumige visual novel library as an Android app, with Moonlight's
game-streaming player embedded so it can stream games from a PC running
Sunshine. This folder is the app's shell: one placeholder screen plus the
player module. The real screens and the player wiring are built on top.

## Licence

The app as a whole is **GPL-3.0** (see `phone/LICENSE`), because it
contains Moonlight's player (`phone/third_party/moonlight-android`,
`phone/android/moonlight`), which is GPL-3.0.

Tsumige's own files — Dart, Kotlin, Gradle scripts, and docs outside the
player module — stay **MPL 2.0** under their file headers.

## Layout

- `lib/`, `test/` — Dart app and widget test.
- `android/app/` — Flutter host app (`app.tsumige.phone`), with the
  native streaming bridge (`StreamBridge.kt`, `MainActivity.kt`).
- `android/moonlight/` — Gradle library module for the player. It builds
  from the submodule; our edits live whole in `overlay/` (see
  `MOONLIGHT-CHANGES.md`).
- `third_party/moonlight-android` — Moonlight submodule, pinned at v12.2.
  Never edit it; never commit its prebuilt libraries elsewhere.

## How to build

Prerequisites: Flutter 3.50.4 and the Android SDK with NDK 28.2.13676358.

```sh
git submodule update --init --recursive
cd phone
flutter pub get
flutter analyze
flutter test
flutter build apk --debug --target-platform android-arm64,android-x64
```

A build without the submodule stops with one sentence telling you to run
the `git submodule update --init --recursive` step above.
