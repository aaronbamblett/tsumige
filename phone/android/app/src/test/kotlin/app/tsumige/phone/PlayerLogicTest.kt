/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

import com.limelight.nvstream.mdns.MdnsComputer
import java.net.InetAddress
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull

class PlayerLogicTest {
    @Test
    fun endResults() {
        assertEquals(
            mapOf("end" to "left", "message" to null, "code" to null),
            endResult("left", null, null),
        )
        assertEquals(
            mapOf("end" to "quit", "message" to null, "code" to null),
            endResult("quit", null, null),
        )
        assertEquals(
            mapOf("end" to "ended", "message" to null, "code" to 0),
            endResult("ended", null, 0),
        )
        assertEquals(
            mapOf("end" to "failed", "message" to "No video", "code" to -100),
            endResult("failed", "No video", -100),
        )
        assertFailsWith<IllegalArgumentException> {
            endResult("busy", null, null)
        }
    }

    @Test
    fun landscapeEvenSize() {
        assertEquals(Pair(2400, 1080), landscapeEvenSize(1080, 2400))
        assertEquals(Pair(2400, 1080), landscapeEvenSize(2400, 1080))
        assertEquals(Pair(2400, 1080), landscapeEvenSize(2401, 1081))
        assertEquals(Pair(1920, 1080), landscapeEvenSize(1920, 1080))
    }

    @Test
    fun playArgs() {
        val parsed = parsePlayArgs(
            mapOf(
                "address" to "192.168.1.2",
                "httpPort" to 47989,
                "httpsPort" to 47984,
                "serverCertificate" to byteArrayOf(1, 2, 3),
                "app" to "Steam",
                "title" to "Steam Big Picture",
                "pcName" to "Desk",
            ),
        )
        assertEquals("192.168.1.2", parsed.address)
        assertEquals(47989, parsed.httpPort)
        assertEquals(47984, parsed.httpsPort)
        assertEquals("Steam", parsed.app)
        assertEquals("Steam Big Picture", parsed.title)
        assertEquals("Desk", parsed.pcName)

        val defaulted = parsePlayArgs(
            mapOf(
                "address" to "192.168.1.2",
                "httpPort" to 47989,
                "httpsPort" to 47984,
                "serverCertificate" to byteArrayOf(1),
                "app" to "Steam",
            ),
        )
        assertEquals("Steam", defaulted.title)
        assertEquals("192.168.1.2", defaulted.pcName)

        assertFailsWith<PlayerArgException> {
            parsePlayArgs(
                mapOf(
                    "address" to "  ",
                    "httpPort" to 47989,
                    "httpsPort" to 47984,
                    "serverCertificate" to byteArrayOf(1),
                    "app" to "Steam",
                ),
            )
        }
        assertFailsWith<PlayerArgException> {
            parsePlayArgs(
                mapOf(
                    "address" to "192.168.1.2",
                    "httpPort" to 70000,
                    "httpsPort" to 47984,
                    "serverCertificate" to byteArrayOf(1),
                    "app" to "Steam",
                ),
            )
        }
        assertFailsWith<PlayerArgException> {
            parsePlayArgs(
                mapOf(
                    "address" to "192.168.1.2",
                    "httpPort" to 47989,
                    "httpsPort" to 47984,
                    "serverCertificate" to byteArrayOf(),
                    "app" to "Steam",
                ),
            )
        }
        assertFailsWith<PlayerArgException> {
            parsePlayArgs(
                mapOf(
                    "address" to "192.168.1.2",
                    "httpPort" to 47989,
                    "httpsPort" to 47984,
                    "serverCertificate" to byteArrayOf(1),
                    "app" to "",
                ),
            )
        }
    }

    @Test
    fun quitArgs() {
        val parsed = parseQuitArgs(
            mapOf(
                "address" to "192.168.1.2",
                "httpPort" to 47989,
                "httpsPort" to 47984,
                "serverCertificate" to byteArrayOf(1, 2, 3),
            ),
        )
        assertEquals("192.168.1.2", parsed.address)
        assertEquals(47984, parsed.httpsPort)
        assertFailsWith<PlayerArgException> {
            parseQuitArgs(
                mapOf(
                    "address" to "192.168.1.2",
                    "httpPort" to 47989,
                    "httpsPort" to 0,
                    "serverCertificate" to byteArrayOf(1),
                ),
            )
        }
    }

    @Test
    fun deviceNameFallback() {
        assertEquals("Pixel 8", displayDeviceName("Pixel 8", "Google", "Pixel 8"))
        assertEquals("Google Pixel 8", displayDeviceName(null, "Google", "Pixel 8"))
        assertEquals("Google Pixel 8", displayDeviceName("  ", "Google", "Pixel 8"))
    }

    @Test
    fun discoverAddressPicksLocalFirst() {
        val local = MdnsComputer(
            "PC",
            InetAddress.getByName("192.168.1.2"),
            InetAddress.getByName("::1") as java.net.Inet6Address,
            47989,
        )
        assertEquals("192.168.1.2", PlayerDiscovery.addressOf(local))
        val v6Only = MdnsComputer("PC", null, InetAddress.getByName("::1") as java.net.Inet6Address, 47989)
        assertEquals("0:0:0:0:0:0:0:1", PlayerDiscovery.addressOf(v6Only))
        assertNull(PlayerDiscovery.addressOf(MdnsComputer("PC", null, null, 47989)))
    }
}
