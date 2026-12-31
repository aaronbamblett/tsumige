/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

import android.annotation.SuppressLint
import android.content.Context
import android.os.Build
import com.limelight.nvstream.mdns.JmDNSDiscoveryAgent
import com.limelight.nvstream.mdns.MdnsComputer
import com.limelight.nvstream.mdns.MdnsDiscoveryAgent
import com.limelight.nvstream.mdns.MdnsDiscoveryListener
import com.limelight.nvstream.mdns.NsdManagerDiscoveryAgent

object PlayerDiscovery {
    const val TIMEOUT_MS = 4000L
    const val QUERY_INTERVAL_MS = 1000

    fun discoverAddresses(context: Context, timeoutMs: Long = TIMEOUT_MS): List<String> {
        val agent = newAgent(context)
        agent.startDiscovery(QUERY_INTERVAL_MS)
        try {
            Thread.sleep(timeoutMs)
        } finally {
            agent.stopDiscovery()
        }
        return agent.computerSet.mapNotNull { addressOf(it) }.distinct().sorted()
    }

    @SuppressLint("NewApi")
    private fun newAgent(context: Context): MdnsDiscoveryAgent {
        val listener = object : MdnsDiscoveryListener {
            override fun notifyComputerAdded(computer: MdnsComputer) {}
            override fun notifyDiscoveryFailure(e: Exception) {}
        }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            NsdManagerDiscoveryAgent(context, listener)
        } else {
            JmDNSDiscoveryAgent(context, listener)
        }
    }

    fun addressOf(computer: MdnsComputer): String? =
        computer.localAddress?.hostAddress ?: computer.ipv6Address?.hostAddress
}
