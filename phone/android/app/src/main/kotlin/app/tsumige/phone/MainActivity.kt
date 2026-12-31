/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var playerBridge: PlayerBridge? = null
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val bridge = PlayerBridge(
            activityProvider = { if (isFinishing || isDestroyed) null else this },
            appContext = applicationContext,
        )
        playerBridge = bridge
        val methodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PlayerBridge.CHANNEL_NAME,
        )
        channel = methodChannel
        bridge.dartQuitCall = { callback ->
            methodChannel.invokeMethod("quit", null, callback)
        }
        bridge.dartConnectedCall = {
            methodChannel.invokeMethod("connected", null)
        }
        methodChannel.setMethodCallHandler { call, result ->
            bridge.handleCall(call, result)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
    }

    override fun onDestroy() {
        playerBridge?.dispose()
        playerBridge = null
        channel?.setMethodCallHandler(null)
        channel = null
        super.onDestroy()
    }
}
