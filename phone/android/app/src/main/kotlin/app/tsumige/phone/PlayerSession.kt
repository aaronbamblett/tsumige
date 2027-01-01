/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.preference.PreferenceManager
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import com.limelight.TsumigeTheme
import java.io.File
import com.limelight.Game
import com.limelight.TsumigePlayerListener
import com.limelight.binding.PlatformBinding
import com.limelight.computers.IdentityManager
import com.limelight.nvstream.http.ComputerDetails
import com.limelight.nvstream.http.HostHttpResponseException
import com.limelight.nvstream.http.NvHTTP
import com.limelight.nvstream.http.PairingManager
import com.limelight.preferences.PreferenceConfiguration
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class PlayerSession(
    private val activityProvider: () -> Activity?,
    appContext: Context,
) {
    private val context = appContext.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val sessionLock = Any()

    companion object {
        private const val QUIT_ANSWER_TIMEOUT_MS = 40000L
        private const val QUIT_CLOSE_TIMEOUT_MS = 15000L
    }
    private var open = false
    private var pendingResult: MethodChannel.Result? = null
    private val replied = AtomicBoolean(false)
    @Volatile
    private var quitDecision: QuitDecision? = null
    @Volatile
    private var quitAnswerTimeout: Runnable? = null
    @Volatile
    private var quitCloseTimeout: Runnable? = null
    private val identityLock = Any()
    private var cachedUniqueId: String? = null

    var dartQuitCall: ((MethodChannel.Result) -> Unit)? = null
    var dartConnectedCall: (() -> Unit)? = null

    private val listener = object : TsumigePlayerListener {
        override fun onStage(text: String) {}
        override fun onConnected() {
            dartConnectedCall?.invoke()
        }
        override fun onQuit() {
            askDartToQuit()
        }
        override fun onEnded(end: String, message: String?, code: Int?) {
            finishPlay(endResult(end, message, code))
        }
    }

    fun tryOpen(): Boolean {
        synchronized(sessionLock) {
            if (open) {
                return false
            }
            open = true
            return true
        }
    }

    fun play(args: PlayArgs, result: MethodChannel.Result) {
        pendingResult = result
        replied.set(false)
        val fresh = QuitDecision()
        quitDecision = fresh
        Game.tsumigeQuitRequested = fresh.quitRequested
        executor.execute {
            try {
                openStream(args)
            } catch (e: HostHttpResponseException) {
                if (e.errorCode == 401) {
                    failPlay("Not paired", 401)
                } else {
                    failPlay("Request failed with code ${e.errorCode}", null)
                }
            } catch (e: PlayerArgException) {
                failPlay(e.message, null)
            } catch (e: Exception) {
                failPlay(e.message?.takeIf { it.isNotBlank() } ?: e.javaClass.simpleName, null)
            }
        }
    }

    fun onReady() {
        mainHandler.post {
            Game.tsumigeCurrent?.tsumigeShowReady()
        }
    }

    fun dispose() {
        executor.shutdownNow()
        Game.tsumigeListener = null
    }

    private fun askDartToQuit() {
        val call = dartQuitCall
        val decision = quitDecision
        if (call == null || decision == null) {
            showQuitFailed()
            return
        }
        quitAnswerTimeout?.let { mainHandler.removeCallbacks(it) }
        if (!decision.onQuitConfirmed()) {
            return
        }
        val attempt = decision.attempt
        Game.tsumigeQuitRequested = decision.quitRequested
        val timeout = Runnable {
            if (decision !== quitDecision || !decision.onAnswerTimeout(attempt)) {
                return@Runnable
            }
            Game.tsumigeQuitRequested = decision.quitRequested
            showQuitFailed()
        }
        quitAnswerTimeout = timeout
        mainHandler.postDelayed(timeout, QUIT_ANSWER_TIMEOUT_MS)
        val callback = object : MethodChannel.Result {
            override fun success(result: Any?) {
                mainHandler.post {
                    if (result != true) {
                        onQuitDeclined(decision, attempt, timeout)
                        return@post
                    }
                    if (decision !== quitDecision || !decision.onAnswer(true, attempt)) {
                        return@post
                    }
                    mainHandler.removeCallbacks(timeout)
                    Game.tsumigeQuitRequested = decision.quitRequested
                    val game = Game.tsumigeCurrent
                    val close = Runnable {
                        if (decision !== quitDecision || !decision.onCloseTimeout(attempt)) {
                            return@Runnable
                        }
                        Game.tsumigeQuitRequested = decision.quitRequested
                        if (!replied.get()) {
                            finishPlay(endResult("quit", null, null))
                            val current = Game.tsumigeCurrent
                            if (current != null && current === game) {
                                current.finish()
                            }
                        }
                    }
                    quitCloseTimeout = close
                    mainHandler.postDelayed(close, QUIT_CLOSE_TIMEOUT_MS)
                }
            }

            override fun error(code: String, message: String?, details: Any?) {
                mainHandler.post {
                    onQuitDeclined(decision, attempt, timeout)
                }
            }

            override fun notImplemented() {
                mainHandler.post {
                    onQuitDeclined(decision, attempt, timeout)
                }
            }
        }
        try {
            call(callback)
        } catch (_: Exception) {
            onQuitDeclined(decision, attempt, timeout)
        }
    }

    private fun onQuitDeclined(decision: QuitDecision, attempt: Int, timeout: Runnable) {
        if (decision !== quitDecision || !decision.onAnswer(false, attempt)) {
            return
        }
        mainHandler.removeCallbacks(timeout)
        Game.tsumigeQuitRequested = decision.quitRequested
        showQuitFailed()
    }

    private fun showQuitFailed() {
        Game.tsumigeCurrent?.tsumigeShowQuitFailed("Failed to quit")
    }

    private fun openStream(args: PlayArgs) {
        val cert = parseCert(args.serverCertificate)
        val uniqueId = uniqueId()
        val tuple = ComputerDetails.AddressTuple(args.address, args.httpPort)
        val nvHttp = NvHTTP(
            tuple,
            args.httpsPort,
            uniqueId,
            cert,
            PlatformBinding.getCryptoProvider(context),
        )
        val details = nvHttp.getComputerDetails(true)
        if (details.pairState != PairingManager.PairState.PAIRED) {
            failPlay("Not paired", 401)
            return
        }
        val match = nvHttp.getAppList().firstOrNull { it.appName == args.app }
        if (match == null) {
            failPlay("App not found: ${args.app}", null)
            return
        }
        val coverPath = confinedCachePath(args.coverPath)
        val backgroundPath = confinedCachePath(args.backgroundPath)
        if ((args.coverPath != null && coverPath == null) ||
            (args.backgroundPath != null && backgroundPath == null)
        ) {
            failPlay("coverPath and backgroundPath must live in the app cache folder", null)
            return
        }
        val activity = activityProvider()
        if (activity == null || activity.isFinishing || activity.isDestroyed) {
            failPlay("Activity is not available", null)
            return
        }
        val started = (activity as? LifecycleOwner)?.lifecycle?.currentState
            ?.isAtLeast(Lifecycle.State.STARTED) == true
        if (!started) {
            finishPlay(endResult("left", null, null))
            return
        }
        val (width, height) = landscapeSize(activity)
        writeStreamPrefs(width, height)
        val intent = Intent(activity, Game::class.java).apply {
            putExtra(Game.EXTRA_HOST, tuple.address)
            putExtra(Game.EXTRA_PORT, tuple.port)
            putExtra(Game.EXTRA_HTTPS_PORT, details.httpsPort)
            putExtra(Game.EXTRA_APP_NAME, match.appName)
            putExtra(Game.EXTRA_APP_ID, match.appId)
            putExtra(Game.EXTRA_APP_HDR, false)
            putExtra(Game.EXTRA_UNIQUEID, uniqueId)
            putExtra(Game.EXTRA_PC_UUID, details.uuid)
            putExtra(Game.EXTRA_PC_NAME, args.pcName)
            putExtra(Game.EXTRA_SERVER_CERT, cert.encoded)
            putExtra(Game.EXTRA_TITLE, args.title)
            putExtra(Game.EXTRA_GAME_ID, args.gameId)
            putExtra(TsumigeTheme.EXTRA_COVER_PATH, coverPath)
            putExtra(TsumigeTheme.EXTRA_BACKGROUND_PATH, backgroundPath)
            putExtra(TsumigeTheme.EXTRA_COLOR_SURFACE, args.colors["surface"] ?: TsumigeTheme.DEFAULT_SURFACE)
            putExtra(TsumigeTheme.EXTRA_COLOR_TEXT, args.colors["text"] ?: TsumigeTheme.DEFAULT_TEXT)
            putExtra(TsumigeTheme.EXTRA_COLOR_MUTED_TEXT, args.colors["mutedText"] ?: TsumigeTheme.DEFAULT_MUTED_TEXT)
            putExtra(TsumigeTheme.EXTRA_COLOR_ACCENT, args.colors["accent"] ?: TsumigeTheme.DEFAULT_ACCENT)
            putExtra(TsumigeTheme.EXTRA_COLOR_ACCENT_BRIGHT, args.colors["accentBright"] ?: TsumigeTheme.DEFAULT_ACCENT_BRIGHT)
            putExtra(TsumigeTheme.EXTRA_COLOR_DANGER, args.colors["danger"] ?: TsumigeTheme.DEFAULT_DANGER)
            putExtra(TsumigeTheme.EXTRA_COLOR_ON_DANGER, args.colors["onDanger"] ?: TsumigeTheme.DEFAULT_ON_DANGER)
            putExtra(TsumigeTheme.EXTRA_COLOR_BORDER, args.colors["border"] ?: TsumigeTheme.DEFAULT_BORDER)
            putExtra(TsumigeTheme.EXTRA_FONT_REGULAR, args.fontRegular)
            putExtra(TsumigeTheme.EXTRA_FONT_SEMIBOLD, args.fontSemibold)
        }
        Game.tsumigeListener = listener
        mainHandler.post {
            try {
                activity.startActivity(intent)
            } catch (e: Exception) {
                failPlay(e.message?.takeIf { it.isNotBlank() } ?: e.javaClass.simpleName, null)
            }
        }
    }

    private fun failPlay(message: String?, code: Int?) {
        finishPlay(endResult("failed", message, code))
    }

    private fun finishPlay(value: Map<String, Any?>) {
        if (!replied.compareAndSet(false, true)) {
            return
        }
        val decision = quitDecision
        decision?.onPlayEnded()
        if (decision != null) {
            Game.tsumigeQuitRequested = decision.quitRequested
        }
        quitAnswerTimeout?.let { mainHandler.removeCallbacks(it) }
        quitCloseTimeout?.let { mainHandler.removeCallbacks(it) }
        quitAnswerTimeout = null
        quitCloseTimeout = null
        val result = synchronized(sessionLock) {
            pendingResult.also {
                pendingResult = null
                open = false
            }
        }
        Game.tsumigeListener = null
        mainHandler.post { result?.success(value) }
    }

    private fun uniqueId(): String {
        cachedUniqueId?.let { return it }
        synchronized(identityLock) {
            cachedUniqueId?.let { return it }
            val created = IdentityManager(context).uniqueId
            cachedUniqueId = created
            return created
        }
    }

    private fun confinedCachePath(path: String?): String? {
        if (path == null) {
            return null
        }
        val cache = context.cacheDir.canonicalPath
        val file = File(path).canonicalPath
        if (file != cache && !file.startsWith("$cache/")) {
            return null
        }
        return file
    }

    private fun parseCert(der: ByteArray): X509Certificate {
        try {
            return CertificateFactory.getInstance("X.509")
                .generateCertificate(ByteArrayInputStream(der)) as X509Certificate
        } catch (_: Exception) {
            throw PlayerArgException("INVALID_ARGS", "serverCertificate is not a valid certificate")
        }
    }

    @Suppress("DEPRECATION")
    private fun landscapeSize(activity: Activity): Pair<Int, Int> {
        // minSdk is 24, past M, so only R+ and older splits remain.
        val (a, b) = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bounds = activity.windowManager.maximumWindowMetrics.bounds
            bounds.width() to bounds.height()
        } else {
            val mode = activity.windowManager.defaultDisplay.mode
            mode.physicalWidth to mode.physicalHeight
        }
        return landscapeEvenSize(a, b)
    }

    @Suppress("DEPRECATION")
    private fun writeStreamPrefs(width: Int, height: Int) {
        PreferenceManager.getDefaultSharedPreferences(context)
            .edit()
            .putString("list_resolution", "${width}x${height}")
            .putString("list_fps", "60")
            .putInt(
                "seekbar_bitrate_kbps",
                PreferenceConfiguration.getDefaultBitrate("${width}x${height}", "60"),
            )
            .putString("video_format", "auto")
            .putBoolean("checkbox_host_audio", true)
            .putString("list_audio_config", "2")
            .putBoolean("checkbox_disable_warnings", true)
            .putBoolean("checkbox_enable_hdr", false)
            .putBoolean("checkbox_enable_pip", false)
            .putBoolean("checkbox_enable_perf_overlay", false)
            .putBoolean("checkbox_enable_post_stream_toast", false)
            .apply()
    }
}
