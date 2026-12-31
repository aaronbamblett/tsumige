package app.tsumige.phone

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var streamBridge: StreamBridge? = null
    private var channel: MethodChannel? = null
    private var pendingLaunchExtras: Map<String, String>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pendingLaunchExtras = extractLaunchExtras(intent)
        val bridge = StreamBridge(
            activityProvider = { if (isFinishing || isDestroyed) null else this },
            appContext = applicationContext,
        )
        streamBridge = bridge
        val methodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            StreamBridge.CHANNEL_NAME,
        )
        channel = methodChannel
        methodChannel.setMethodCallHandler { call, result ->
            if (call.method == "getLaunchExtras") {
                val extras = pendingLaunchExtras
                pendingLaunchExtras = null
                result.success(extras)
            } else {
                bridge.handleCall(call, result)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val extras = extractLaunchExtras(intent) ?: return
        val activeChannel = channel
        if (activeChannel != null) {
            activeChannel.invokeMethod("onLaunchExtras", extras)
        } else {
            pendingLaunchExtras = extras
        }
    }

    override fun onDestroy() {
        streamBridge?.dispose()
        streamBridge = null
        channel?.setMethodCallHandler(null)
        channel = null
        super.onDestroy()
    }

    private fun extractLaunchExtras(source: Intent?): Map<String, String>? {
        if (source == null) return null
        val map = mutableMapOf<String, String>()
        source.getStringExtra("host")?.let { map["host"] = it }
        source.getStringExtra("action")?.let { map["action"] = it }
        source.getStringExtra("app")?.let { map["app"] = it }
        return if (map.isEmpty()) null else map
    }
}
