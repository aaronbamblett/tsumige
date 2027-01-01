/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class PlayerBridge(
    activityProvider: () -> Activity?,
    appContext: Context,
) {
    private val context = appContext.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newCachedThreadPool()
    private val session = PlayerSession(activityProvider, context)

    var dartQuitCall: ((MethodChannel.Result) -> Unit)?
        get() = session.dartQuitCall
        set(value) {
            session.dartQuitCall = value
        }

    var dartConnectedCall: (() -> Unit)?
        get() = session.dartConnectedCall
        set(value) {
            session.dartConnectedCall = value
        }

    fun handleCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "identity" -> runAsync(result) {
                mapOf(
                    "certificatePem" to PlayerIdentity.certificatePem(context),
                    "deviceName" to PlayerIdentity.deviceName(context),
                )
            }

            "play" -> {
                val args = try {
                    parsePlayArgs(call.arguments as? Map<String, Any?> ?: emptyMap())
                } catch (e: PlayerArgException) {
                    result.error(e.code, e.message, null)
                    return
                }
                if (!session.tryOpen()) {
                    result.error("BUSY", "A stream is already open", null)
                    return
                }
                session.play(args, result)
            }

            "discover" -> runAsync(result) {
                PlayerDiscovery.discoverAddresses(context)
            }

            "ready" -> {
                session.onReady()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    fun dispose() {
        session.dispose()
        executor.shutdownNow()
    }

    private fun runAsync(result: MethodChannel.Result, block: () -> Any?) {
        executor.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (e: PlayerArgException) {
                mainHandler.post { result.error(e.code, e.message, null) }
            } catch (e: Exception) {
                val message = e.message?.takeIf { it.isNotBlank() } ?: e.javaClass.simpleName
                mainHandler.post { result.error("NATIVE_ERROR", message, null) }
            }
        }
    }

    companion object {
        const val CHANNEL_NAME = "tsumige/player"
    }
}
