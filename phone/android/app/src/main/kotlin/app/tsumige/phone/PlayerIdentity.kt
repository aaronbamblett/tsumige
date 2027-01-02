/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

import android.content.Context
import android.os.Build
import android.provider.Settings
import com.limelight.binding.crypto.AndroidCryptoProvider

object PlayerIdentity {
    fun certificatePem(context: Context): String {
        val pem = AndroidCryptoProvider(context).pemEncodedClientCertificate
            ?: throw PlayerArgException("NATIVE_ERROR", "Client certificate is not available")
        return String(pem, Charsets.UTF_8)
    }

    fun deviceName(context: Context): String {
        val global = try {
            Settings.Global.getString(context.contentResolver, "device_name")
        } catch (_: Exception) {
            null
        }
        return displayDeviceName(global, Build.MANUFACTURER, Build.MODEL)
    }
}
