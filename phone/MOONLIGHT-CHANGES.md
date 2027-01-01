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
   - **What:** Removed `import com.limelight.utils.Dialog`, `import com.limelight.utils.SpinnerDialog`, and `import android.widget.Toast`; removed the `spinner` field and every `SpinnerDialog`, `Dialog`, and `Toast` call in this file.
   - **Why:** The stream screen must show no Moonlight dialog, spinner, or toast. All of them are replaced by calls to our `TsumigePlayerListener` interface (below), and the connecting state is shown by our own black overlay view instead of `SpinnerDialog`.
   - **What:** Removed the port-connectivity probe (`MoonBridge.testClientConnectivity`) from `stageFailed` and `connectionTerminated`; the port flags are still appended to the failure message in both.
   - **Why:** The probe does network I/O on the failure path and its "blocked network" verdict has nowhere to go once dialogs are gone. The failure message keeps the check-ports hint.
   - **What:** Added `EXTRA_TITLE`, static `tsumigeListener` / `tsumigeQuitRequested`, and private `tsumigeEndReported` / `tsumigeConnectingView` / `tsumigeStageView` state, plus `showTsumigeConnecting`, `hideTsumigeConnecting`, `tsumigeStage`, and `tsumigeEnd` helpers.
   - **Why:** This is the whole embedding contract. `tsumigeListener` carries `onStage` / `onConnected` / `onEnded` to our Kotlin; `tsumigeQuitRequested` (mirrored from the Kotlin quit attempt when asking Dart, before the answer) maps the next termination to `quit`; `tsumigeEnd` reports each end exactly once. The helpers draw the plain black screen with the title and `Connecting to <PC name>…` until the first picture.
   - **What:** `onCreate` always sets fullscreen cutout mode (`LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS`) and `FLAG_KEEP_SCREEN_ON` instead of gating cutout mode on `stretchVideo` / native resolution.
   - **Why:** The player always draws into the camera cutout area and the screen stays on while connecting.
   - **What:** `stageFailed` reports `onEnded("failed", message, errorCode)` and finishes; the AVC-missing early return reports `onEnded("failed", …, null)` and finishes.
   - **Why:** Never connected (or cannot decode) maps to `failed`.
   - **What:** `connectionTerminated` reports `onEnded("quit", null, null)` when our quit was requested, `onEnded("ended", null, errorCode)` on graceful termination, else `onEnded("failed", message, errorCode)`; then finishes.
   - **Why:** After our own quit, and when the PC ends the session, no error is shown whatever code arrives. Anything else is a broken connection: `failed`.
   - **What:** `connectionStarted` keeps our connecting overlay, switches its line to `Launching…`, and calls `onConnected()`; Dart hides the overlay through `tsumigeShowReady()` once the game window stands, the stream ends any other way, or 90 s pass.
   - **Why:** The first picture is the PC wallpaper while the game window still starts; the phone screen stays until the game is really there.
   - **What:** `stageStarting`, `displayMessage`, `displayTransientMessage`, and the poor-connection branch of `connectionStatusUpdate` call `tsumigeStage(text)` instead of touching the spinner, a toast, or the notification overlay.
   - **Why:** Every remaining Moonlight message in the stream screen goes through the interface; there is no other on-screen text of ours after the first picture.
   - **What:** `tsumigeStage` forwards stage texts to `tsumigeListener` only and never rewrites the connecting line.
   - **Why:** The screen stays on `Connecting to <PC>…` while later stages still reach the app.
   - **What:** `onStop` keeps `stopConnection`, the decoder-tombstone reset, and `finish`, but drops the dialog closes and the latency toast; leaving reports `onEnded("away", null, null)` when `isFinishing()` is false and `onEnded("left", null, null)` once `finish()` already ran (Disconnect, Cancel, back), unless an end was already reported.
   - **Why:** Switching app, home, or screen off ends the stream but not the game, and Dart plays it again on return: `away`. Leaving through our own finish ends it the old way: `left`. The tombstone reset is crash bookkeeping, not UI, so it stays.
   - **What:** Finger touches route to our `TsumigeTouch` unless the touchpad switch is on, when Moonlight's relative touch runs; a whole `MotionEvent` is converted with one zoom snapshot and fed in one call; the three-finger keyboard shortcut is gone; `onStop` releases any held button.
   - **Why:** Tap to click, hold for right click, drag, two-finger scroll, and pinch to zoom live in one tested place; pen, mouse, and controller input stay Moonlight's.
   - **What:** The connecting screen is now our own layout (blurred art, cover, title, spinner with `Connecting to <PC>…`, Cancel, back hint); while the connecting screen is up (`Connecting to…` or `Launching…`), Cancel and back leave the stream through `finish` (reported as `left`, the game keeps running), and back never opens the game menu; back opens a game menu (title, close, keyboard, pan-and-zoom and touchpad switches, Disconnect, Quit game with confirm dialog) via `OnBackInvokedDispatcher` on Android 13 and `onBackPressed` below once the connecting screen is gone; confirming Quit asks the Dart side through `onQuit` and raises the flag from that quit attempt, so any end of that stream counts as `quit` until Dart answers false, errors, or 40 s pass, and a true answer closes the screen if the stream is still there 15 s later; pressing Quit again after a failed attempt asks again with fresh timers while a late answer from an earlier attempt changes nothing; both timers and a late answer belong to that play only, so starting another game within 15 s of a quit leaves the new stream alone.
   - **Why:** Back plays the menu role; the picture keeps running behind it; touches on the menu never reach the PC; ending the stream never closes somebody's game; a normal quit is reported as `quit` even though the PC closes the game before Dart answers, while a failed quit still reports a later lost connection as a failure.
  - **What:** `EXTRA_GAME_ID` carries the game id from the play call; `tsumige_gamepad_<id>` and `tsumige_keys_<id>` in the default prefs remember the Gamepad switch and the picked keys per game; both are loaded before the stream is configured and `prefConfig.onscreenController` follows the switch, so the gamepad mask includes gamepad 1 from the start; opening the menu, `onStop` and picture-in-picture call `release()`, and the view is `GONE` in picture-in-picture.
  - **Why:** Each game keeps its own controls without touching Moonlight's prefs; the PC adds or removes the gamepad through the same `prefConfig` object `getActiveControllerMask` reads.
  - **What:** Our `TsumigeControls` view is added above the stream and below the menu and the connecting screen; the buttons appear once the connecting screen is gone; pad output goes to `controllerHandler.reportOscState` with centred sticks and key output to `keyboardEvent`; switching the gamepad on sets the flag then sends one neutral state, switching off clears it then sends one neutral state, and nothing is sent before the connection exists. Moonlight's `VirtualController` is never created: its field, creation, PiP, `onStop`, `onConfigurationChanged` and touch-mode uses are gone.
  - **Why:** Our view replaces the OSC; the neutral states are what the PC needs to add or drop the gamepad at runtime.

2. `phone/android/moonlight/overlay/java/com/limelight/utils/Dialog.java`
   - **What:** Removed the `AlertDialog.BUTTON_NEUTRAL` ("Help") button in `Dialog.run()` that called `HelpLauncher.launchTroubleshooting(activity)`.
   - **Why:** Avoids pulling in `HelpLauncher` and `HelpActivity` (Moonlight app UI screens).

3. `phone/android/moonlight/overlay/AndroidManifest.xml`
   - **What:** Replaced Moonlight's application manifest with a library manifest containing only the permissions, optional hardware features, `android.game_mode_config` metadata, `com.limelight.Game` activity, and `com.limelight.binding.input.driver.UsbDriverService` service.
   - **Why:** Library modules cannot declare launcher activities, providers, or application-level attributes that belong to the host Flutter app (`PcView`, `AppView`, `ShortcutTrampoline`, `StreamSettings`, `AddComputerManually`, `HelpActivity`, `PosterContentProvider`, `DiscoveryService`, and `ComputerManagerService` were omitted).

## New files (ours, not edited copies)

- `phone/android/moonlight/overlay/java/com/limelight/TsumigePlayerListener.java` — the one small Java interface Moonlight calls: `onStage(text)`, `onConnected()`, `onQuit()`, `onEnded(end, message, code)`. Our Kotlin in the app module implements it; the app sets `Game.tsumigeListener` before opening the player.
- `phone/android/moonlight/overlay/java/com/limelight/TsumigeTouch.java` — pure-logic finger gestures (tap, hold, drag, pan, two-finger scroll, pinch zoom with pan, 1x–4x, no edge gaps, double tap from the last lift to the next touch-down, delayed click release), fed whole events from `Game` and covered by JVM tests. No Android types.
- `phone/android/moonlight/overlay/java/com/limelight/TsumigeTheme.java` — look of the stream screens from the extra `play` values (cover/background paths, eight ARGB colors, two Inter font keys, one shared text-view helper); missing values fall back to black, white, and the system font.
- `phone/android/moonlight/overlay/java/com/limelight/TsumigeConnecting.java` — the connecting screen layout above, blurred in dp with `RenderEffect` on Android 12 and a dark tint below, dimming to the screen edges while content keeps clear of the cutout; the root swallows touches and `showLaunching` swaps the line to `Launching…`.
- `phone/android/moonlight/overlay/java/com/limelight/TsumigeMenu.java` — the in-game menu and quit confirm dialog above, with accent 22 dp row icons, flat switches, the dialog over the dimmed game without the side panel, one full-screen dim layer with the dialog's overlay only catching taps, the panel widened by the cutout inset instead of narrowed by its padding, 48 dp touch areas, content descriptions, scrolling rows, and cutout-safe content; the menu adds a Gamepad switch (host `isGamepadOn` / `onSetGamepad`), a Keys row with the chosen keys and a chevron opening a key picker page (`chosenKeys` / `onSetKeys`, back returns to the menu, close returns to the game), and a fixed footer with glass Disconnect and Quit game buttons below a 1 dp line while the rows scroll between header and footer.
- `phone/android/moonlight/overlay/java/com/limelight/TsumigeControls.java` — the on-screen gamepad and keys view above, reporting pad state and key presses through its Output.
- `phone/android/moonlight/overlay/java/com/limelight/TsumigeKeys.java` — the pure key picker model: the key table (label, Android keycode), the picker rows, and `parse(String)` / `format(List)` for the saved text (unknown names dropped, at most 6, choosing order kept).
- `phone/android/moonlight/overlay/res/drawable/tsumige_*.xml` — the ten used 24 px regular Fluent icons as vector drawables (`tsumige_gamepad.xml`, `tsumige_keys.xml` and `tsumige_chevron.xml` are xbox_controller, keyboard_layout_float and chevron_right); the MIT text sits beside them in `phone/android/moonlight/overlay/LICENSE-fluentui-system-icons.txt`.
- `phone/android/moonlight/build.gradle.kts` — Android library module build config (`com.android.library`, `namespace = "com.limelight"`, `ndkVersion = "28.2.13676358"`, `compileSdk = 37`, `buildToolsVersion = "36.0.0"`, ABIs `arm64-v8a`, `armeabi-v7a` and `x86_64`, `ROOT_BUILD = false`, `PRODUCT_FLAVOR=nonRoot`, `ndkBuild` pointing straight at the submodule's `src/main/jni/Android.mk`).

## Notes on prebuilt native dependencies

- Moonlight `v12.2` vendors prebuilt `libcrypto.a` (OpenSSL) and `libopus.a` (Opus) directly under `app/src/main/jni/moonlight-core/{openssl,opus}/` rather than using a `setupDeps` Gradle download task. Those vendored static libraries and headers are used straight from the submodule and are never committed to this repository.
