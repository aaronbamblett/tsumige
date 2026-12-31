# Edits to Moonlight Files

Source baseline: `phone/third_party/moonlight-android` (tag `v12.2`,
commit `b48494c`).

The files below live whole in `phone/android/moonlight/overlay/`, in the
same folder structure. The `syncMoonlightSources` Gradle task in
`phone/android/moonlight/build.gradle.kts` copies the originals from the
submodule plus the overlay into the module's build folder and feeds that
to the source set, so an edited file never compiles twice. The submodule
itself is never edited.

## Edited files

1. `phone/android/moonlight/overlay/java/com/limelight/Game.java`
   - **What:** Removed `import com.limelight.utils.ServerHelper` and `import com.limelight.utils.ShortcutHelper`; replaced the two references to `ServerHelper.CONNECTION_TEST_SERVER` in `stageFailed` and `connectionTerminated` with the literal `"android.conntest.moonlight-stream.org"`; removed the `ShortcutHelper` reporting block at the end of `connectionStarted`.
   - **Why:** `ServerHelper` pulls in `AppView`, `ShortcutTrampoline`, and `ComputerManagerService`; `ShortcutHelper` pulls in the launcher-shortcut subsystem. Neither is needed for embedding the stream activity.

2. `phone/android/moonlight/overlay/java/com/limelight/utils/Dialog.java`
   - **What:** Removed the `AlertDialog.BUTTON_NEUTRAL` ("Help") button in `Dialog.run()` that called `HelpLauncher.launchTroubleshooting(activity)`.
   - **Why:** Avoids pulling in `HelpLauncher` and `HelpActivity` (Moonlight app UI screens).

3. `phone/android/moonlight/overlay/AndroidManifest.xml`
   - **What:** Replaced Moonlight's application manifest with a library manifest containing only the permissions, optional hardware features, `android.game_mode_config` metadata, `com.limelight.Game` activity, and `com.limelight.binding.input.driver.UsbDriverService` service.
   - **Why:** Library modules cannot declare launcher activities, providers, or application-level attributes that belong to the host Flutter app (`PcView`, `AppView`, `ShortcutTrampoline`, `StreamSettings`, `AddComputerManually`, `HelpActivity`, `PosterContentProvider`, `DiscoveryService`, and `ComputerManagerService` were omitted).

## New module wiring files (not edited copies)

- `phone/android/moonlight/build.gradle.kts` — Android library module build config (`com.android.library`, `namespace = "com.limelight"`, `ndkVersion = "28.2.13676358"`, `compileSdk = 37`, `buildToolsVersion = "36.0.0"`, ABIs `arm64-v8a`, `armeabi-v7a` and `x86_64`, `ROOT_BUILD = false`, `PRODUCT_FLAVOR=nonRoot`, `ndkBuild` pointing straight at the submodule's `src/main/jni/Android.mk`).

## Notes on prebuilt native dependencies

- Moonlight `v12.2` vendors prebuilt `libcrypto.a` (OpenSSL) and `libopus.a` (Opus) directly under `app/src/main/jni/moonlight-core/{openssl,opus}/` rather than using a `setupDeps` Gradle download task. Those vendored static libraries and headers are used straight from the submodule and are never committed to this repository.
