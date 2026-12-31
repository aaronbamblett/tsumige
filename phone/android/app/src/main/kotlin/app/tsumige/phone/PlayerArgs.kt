/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

class PlayerArgException(val code: String, override val message: String) : Exception(message)

data class PlayArgs(
    val address: String,
    val httpPort: Int,
    val httpsPort: Int,
    val serverCertificate: ByteArray,
    val app: String,
    val title: String,
    val pcName: String,
    val coverPath: String?,
    val backgroundPath: String?,
    val colors: Map<String, Int>,
    val fontRegular: String?,
    val fontSemibold: String?,
)

data class QuitArgs(
    val address: String,
    val httpPort: Int,
    val httpsPort: Int,
    val serverCertificate: ByteArray,
)

private fun requiredText(args: Map<String, Any?>, key: String): String {
    val value = args[key] as? String
    if (value.isNullOrBlank()) {
        throw PlayerArgException("INVALID_ARGS", "$key is required")
    }
    return value.trim()
}

private fun optionalText(args: Map<String, Any?>, key: String): String =
    (args[key] as? String)?.trim().orEmpty()

private fun requiredPort(args: Map<String, Any?>, key: String): Int {
    val value = (args[key] as? Number)?.toInt()
    if (value == null || value < 1 || value > 65535) {
        throw PlayerArgException("INVALID_ARGS", "$key must be a port from 1 to 65535")
    }
    return value
}

private fun requiredCert(args: Map<String, Any?>): ByteArray {
    val value = args["serverCertificate"] as? ByteArray
    if (value == null || value.isEmpty()) {
        throw PlayerArgException("INVALID_ARGS", "serverCertificate is required")
    }
    return value
}

fun parsePlayArgs(args: Map<String, Any?>): PlayArgs {
    val address = requiredText(args, "address")
    val app = requiredText(args, "app")
    val title = optionalText(args, "title").ifEmpty { app }
    val pcName = optionalText(args, "pcName").ifEmpty { address }
    val fonts = args["fontAsset"] as? Map<*, *>
    return PlayArgs(
        address = address,
        httpPort = requiredPort(args, "httpPort"),
        httpsPort = requiredPort(args, "httpsPort"),
        serverCertificate = requiredCert(args),
        app = app,
        title = title,
        pcName = pcName,
        coverPath = (args["coverPath"] as? String)?.trim().takeUnless { it.isNullOrEmpty() },
        backgroundPath = (args["backgroundPath"] as? String)?.trim().takeUnless { it.isNullOrEmpty() },
        colors = parseColors(args["colors"]),
        fontRegular = (fonts?.get("regular") as? String)?.trim().takeUnless { it.isNullOrEmpty() },
        fontSemibold = (fonts?.get("semibold") as? String)?.trim().takeUnless { it.isNullOrEmpty() },
    )
}

private fun parseColors(value: Any?): Map<String, Int> {
    val map = value as? Map<*, *> ?: return emptyMap()
    val out = mutableMapOf<String, Int>()
    for ((key, number) in map) {
        val name = key as? String ?: continue
        val color = (number as? Number)?.toInt() ?: continue
        out[name] = color
    }
    return out
}

fun parseQuitArgs(args: Map<String, Any?>): QuitArgs =
    QuitArgs(
        address = requiredText(args, "address"),
        httpPort = requiredPort(args, "httpPort"),
        httpsPort = requiredPort(args, "httpsPort"),
        serverCertificate = requiredCert(args),
    )

fun endResult(end: String, message: String?, code: Int?): Map<String, Any?> {
    require(end == "left" || end == "quit" || end == "ended" || end == "failed") {
        "Unknown end: $end"
    }
    return mapOf("end" to end, "message" to message, "code" to code)
}

fun landscapeEvenSize(a: Int, b: Int): Pair<Int, Int> =
    Pair(maxOf(a, b) and 1.inv(), minOf(a, b) and 1.inv())

fun displayDeviceName(globalName: String?, manufacturer: String, model: String): String {
    if (!globalName.isNullOrBlank()) {
        return globalName
    }
    return "$manufacturer $model".trim()
}
