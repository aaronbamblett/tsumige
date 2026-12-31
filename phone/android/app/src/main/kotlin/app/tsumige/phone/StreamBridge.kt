package app.tsumige.phone

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.preference.PreferenceManager
import android.util.DisplayMetrics
import android.util.Log
import com.limelight.Game
import com.limelight.binding.PlatformBinding
import com.limelight.computers.IdentityManager
import com.limelight.nvstream.http.ComputerDetails
import com.limelight.nvstream.http.NvHTTP
import com.limelight.nvstream.http.PairingManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.File
import java.security.MessageDigest
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class StreamBridge(
    private val activityProvider: () -> Activity?,
    appContext: Context,
) {
    private val context = appContext.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor: ExecutorService = Executors.newCachedThreadPool()
    private val identityLock = Any()
    @Volatile
    private var cachedIdentity: IdentityManager? = null

    fun handleCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "serverInfo" -> {
                val host = call.argument<String>("host")?.trim().orEmpty()
                if (host.isEmpty()) {
                    Log.e(LOG_TAG, "serverInfo error=INVALID_ARGS Host is required")
                    result.error("INVALID_ARGS", "Host is required", null)
                    return
                }
                runAsync(result, "serverInfo") {
                    fetchServerInfo(host)
                }
            }

            "pair" -> {
                val host = call.argument<String>("host")?.trim().orEmpty()
                val pin = call.argument<String>("pin")?.trim().orEmpty()
                if (host.isEmpty() || !PIN_REGEX.matches(pin)) {
                    Log.e(LOG_TAG, "pair error=INVALID_ARGS host=$host pin=$pin")
                    result.error("INVALID_ARGS", "Host and 4-digit PIN are required", null)
                    return
                }
                Log.i(LOG_TAG, "pair start host=$host pin=$pin")
                runAsync(result, "pair") {
                    performPair(host, pin)
                }
            }

            "listApps" -> {
                val host = call.argument<String>("host")?.trim().orEmpty()
                if (host.isEmpty()) {
                    Log.e(LOG_TAG, "listApps error=INVALID_ARGS Host is required")
                    result.error("INVALID_ARGS", "Host is required", null)
                    return
                }
                runAsync(result, "listApps") {
                    fetchApps(host)
                }
            }

            "start" -> {
                val host = call.argument<String>("host")?.trim().orEmpty()
                val appName = call.argument<String>("appName") ?: ""
                if (host.isEmpty()) {
                    Log.e(LOG_TAG, "start error=INVALID_ARGS Host is required")
                    result.error("INVALID_ARGS", "Host is required", null)
                    return
                }
                if (appName.isEmpty()) {
                    Log.e(LOG_TAG, "start error=INVALID_ARGS App name is required")
                    result.error("INVALID_ARGS", "App name is required", null)
                    return
                }
                runAsync(result, "start") {
                    startStream(host, appName)
                }
            }

            "log" -> {
                val message = call.argument<String>("message").orEmpty()
                val isError = call.argument<Boolean>("isError") ?: false
                if (isError) {
                    Log.e(LOG_TAG, message)
                } else {
                    Log.i(LOG_TAG, message)
                }
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    fun dispose() {
        executor.shutdownNow()
    }

    private fun runAsync(
        result: MethodChannel.Result,
        opName: String,
        block: () -> Any?,
    ) {
        executor.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (e: BridgeException) {
                Log.e(LOG_TAG, "$opName error=${e.code} ${e.message}")
                mainHandler.post { result.error(e.code, e.message, null) }
            } catch (t: Throwable) {
                val msg = t.message?.takeIf { it.isNotBlank() } ?: t.javaClass.simpleName
                Log.e(LOG_TAG, "$opName error=NATIVE_ERROR $msg", t)
                mainHandler.post { result.error("NATIVE_ERROR", msg, null) }
            }
        }
    }

    private fun getUniqueId(): String {
        val existing = cachedIdentity
        if (existing != null) return existing.uniqueId
        synchronized(identityLock) {
            val second = cachedIdentity
            if (second != null) return second.uniqueId
            val created = IdentityManager(context)
            cachedIdentity = created
            return created.uniqueId
        }
    }

    private fun parseHost(rawHost: String): ComputerDetails.AddressTuple {
        val trimmed = rawHost.trim()
        if (trimmed.isEmpty()) {
            throw BridgeException("INVALID_ARGS", "Host is required")
        }
        if (trimmed.startsWith("[")) {
            val closeIdx = trimmed.indexOf(']')
            if (closeIdx <= 1) {
                throw BridgeException("INVALID_ARGS", "Invalid IPv6 host: $trimmed")
            }
            val addr = trimmed.substring(1, closeIdx)
            val rest = trimmed.substring(closeIdx + 1)
            val port = if (rest.startsWith(":")) {
                rest.substring(1).toIntOrNull()
                    ?: throw BridgeException("INVALID_ARGS", "Invalid port in host: $trimmed")
            } else if (rest.isEmpty()) {
                NvHTTP.DEFAULT_HTTP_PORT
            } else {
                throw BridgeException("INVALID_ARGS", "Invalid host format: $trimmed")
            }
            return ComputerDetails.AddressTuple(addr, port)
        }
        val colonIdx = trimmed.lastIndexOf(':')
        if (colonIdx > 0 && trimmed.indexOf(':') == colonIdx) {
            val addr = trimmed.substring(0, colonIdx)
            val port = trimmed.substring(colonIdx + 1).toIntOrNull()
                ?: throw BridgeException("INVALID_ARGS", "Invalid port in host: $trimmed")
            return ComputerDetails.AddressTuple(addr, port)
        }
        return ComputerDetails.AddressTuple(trimmed, NvHTTP.DEFAULT_HTTP_PORT)
    }

    private fun certFileFor(tuple: ComputerDetails.AddressTuple): File {
        val dir = File(context.filesDir, "server_certs")
        if (!dir.exists()) {
            dir.mkdirs()
        }
        val key = "${tuple.address.lowercase(Locale.ROOT)}:${tuple.port}"
        val digest = MessageDigest.getInstance("SHA-256").digest(key.toByteArray(Charsets.UTF_8))
        val hex = digest.joinToString("") { "%02x".format(it) }
        return File(dir, "$hex.der")
    }

    private fun loadServerCert(tuple: ComputerDetails.AddressTuple): X509Certificate? {
        val file = certFileFor(tuple)
        if (!file.exists()) return null
        return try {
            val bytes = file.readBytes()
            CertificateFactory.getInstance("X.509")
                .generateCertificate(ByteArrayInputStream(bytes)) as X509Certificate
        } catch (_: Exception) {
            null
        }
    }

    private fun saveServerCert(tuple: ComputerDetails.AddressTuple, cert: X509Certificate) {
        certFileFor(tuple).writeBytes(cert.encoded)
    }

    private fun fetchServerInfo(host: String): Map<String, Any> {
        val tuple = parseHost(host)
        val serverCert = loadServerCert(tuple)
        val nvHttp = NvHTTP(
            tuple,
            0,
            getUniqueId(),
            serverCert,
            PlatformBinding.getCryptoProvider(context),
        )
        val details = nvHttp.getComputerDetails(true)
        val paired = details.pairState == PairingManager.PairState.PAIRED
        val response = mapOf(
            "pcName" to (details.name ?: "UNKNOWN"),
            "paired" to paired,
            "runningAppId" to details.runningGameId,
        )
        Log.i(
            LOG_TAG,
            "serverInfo host=$host pcName=${response["pcName"]} paired=$paired runningAppId=${details.runningGameId}",
        )
        return response
    }

    private fun performPair(host: String, pin: String): Map<String, Any?> {
        val tuple = parseHost(host)
        val existingCert = loadServerCert(tuple)
        val nvHttp = NvHTTP(
            tuple,
            0,
            getUniqueId(),
            existingCert,
            PlatformBinding.getCryptoProvider(context),
        )
        val serverInfo = nvHttp.getServerInfo(true)
        if (nvHttp.getPairState(serverInfo) == PairingManager.PairState.PAIRED) {
            Log.i(LOG_TAG, "pair host=$host pin=$pin status=paired alreadyPaired=true")
            return mapOf("status" to "paired", "message" to "Already paired")
        }
        val pm = nvHttp.pairingManager
        val state = pm.pair(serverInfo, pin)
        val response: Map<String, Any?> = when (state) {
            PairingManager.PairState.PAIRED -> {
                val pairedCert = pm.pairedCert
                    ?: throw BridgeException("PAIR_ERROR", "Pairing succeeded without server certificate")
                saveServerCert(tuple, pairedCert)
                mapOf("status" to "paired", "message" to "Paired")
            }

            PairingManager.PairState.PIN_WRONG ->
                mapOf("status" to "wrong_pin", "message" to "Wrong PIN")

            PairingManager.PairState.ALREADY_IN_PROGRESS ->
                mapOf("status" to "error", "message" to "Pairing already in progress")

            PairingManager.PairState.FAILED,
            PairingManager.PairState.NOT_PAIRED,
            ->
                mapOf("status" to "error", "message" to "Pairing failed")
        }
        Log.i(
            LOG_TAG,
            "pair host=$host pin=$pin status=${response["status"]} message=${response["message"]}",
        )
        return response
    }

    private fun fetchApps(host: String): List<Map<String, Any>> {
        val tuple = parseHost(host)
        val serverCert = loadServerCert(tuple)
            ?: throw BridgeException("NOT_PAIRED", "Host is not paired")
        val nvHttp = NvHTTP(
            tuple,
            0,
            getUniqueId(),
            serverCert,
            PlatformBinding.getCryptoProvider(context),
        )
        val apps = nvHttp.getAppList().map { app ->
            mapOf(
                "id" to app.appId,
                "name" to app.appName,
            )
        }
        Log.i(LOG_TAG, "listApps host=$host count=${apps.size} apps=${apps.map { "${it["id"]}:${it["name"]}" }}")
        return apps
    }

    @Suppress("DEPRECATION")
    private fun applyTestStreamPreferences(activity: Activity) {
        val (width, height) = physicalLandscapeSize(activity)
        Log.i(LOG_TAG, "stream size ${width}x${height}")
        PreferenceManager.getDefaultSharedPreferences(context)
            .edit()
            .putString("list_resolution", "${width}x${height}")
            .putBoolean("checkbox_touchscreen_trackpad", false)
            .putString("list_fps", "60")
            .putInt("seekbar_bitrate_kbps", 20000)
            .putString("video_format", "neverh265")
            .putString("list_audio_config", "2")
            .putBoolean("checkbox_enable_hdr", false)
            .commit()
    }

    @Suppress("DEPRECATION")
    private fun physicalLandscapeSize(activity: Activity): Pair<Int, Int> {
        val (a, b) = when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> {
                val bounds = activity.windowManager.maximumWindowMetrics.bounds
                bounds.width() to bounds.height()
            }
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.M -> {
                val mode = activity.windowManager.defaultDisplay.mode
                mode.physicalWidth to mode.physicalHeight
            }
            else -> {
                val metrics = DisplayMetrics()
                activity.windowManager.defaultDisplay.getRealMetrics(metrics)
                metrics.widthPixels to metrics.heightPixels
            }
        }
        return (maxOf(a, b) and 1.inv()) to (minOf(a, b) and 1.inv())
    }

    private fun startStream(host: String, appName: String): Map<String, Any> {
        val tuple = parseHost(host)
        val serverCert = loadServerCert(tuple)
            ?: throw BridgeException("NOT_PAIRED", "Host is not paired")
        val uniqueId = getUniqueId()
        val nvHttp = NvHTTP(
            tuple,
            0,
            uniqueId,
            serverCert,
            PlatformBinding.getCryptoProvider(context),
        )
        val details = nvHttp.getComputerDetails(true)
        if (details.pairState != PairingManager.PairState.PAIRED) {
            throw BridgeException("NOT_PAIRED", "Host is not paired")
        }
        val matched = nvHttp.getAppList().firstOrNull { it.appName == appName }
            ?: throw BridgeException("APP_NOT_FOUND", "App not found: $appName")

        val activity = activityProvider()
            ?: throw BridgeException("NO_ACTIVITY", "Activity is not available")
        applyTestStreamPreferences(activity)
        val intent = Intent(activity, Game::class.java).apply {
            putExtra(Game.EXTRA_HOST, tuple.address)
            putExtra(Game.EXTRA_PORT, tuple.port)
            putExtra(Game.EXTRA_HTTPS_PORT, details.httpsPort)
            putExtra(Game.EXTRA_APP_NAME, matched.appName)
            putExtra(Game.EXTRA_APP_ID, matched.appId)
            putExtra(Game.EXTRA_APP_HDR, false)
            putExtra(Game.EXTRA_UNIQUEID, uniqueId)
            putExtra(Game.EXTRA_PC_UUID, details.uuid)
            putExtra(Game.EXTRA_PC_NAME, details.name)
            putExtra(Game.EXTRA_SERVER_CERT, serverCert.encoded)
        }
        mainHandler.post {
            activity.startActivity(intent)
        }
        Log.i(LOG_TAG, "start host=$host appName=${matched.appName} appId=${matched.appId} launched=true")
        return mapOf(
            "started" to true,
            "appId" to matched.appId,
            "appName" to matched.appName,
        )
    }

    private class BridgeException(val code: String, override val message: String) : Exception(message)

    companion object {
        const val CHANNEL_NAME = "tsumige/stream"
        const val LOG_TAG = "StreamSpike"
        private val PIN_REGEX = Regex("^\\d{4}$")
    }
}
