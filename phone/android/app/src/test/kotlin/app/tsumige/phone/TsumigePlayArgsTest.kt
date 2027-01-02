/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class TsumigePlayArgsTest {
    private fun base(extra: Map<String, Any?> = emptyMap()): Map<String, Any?> =
        mapOf(
            "address" to "192.168.1.2",
            "httpPort" to 47989,
            "httpsPort" to 47984,
            "serverCertificate" to byteArrayOf(1, 2, 3),
            "app" to "Steam",
            "gameId" to "g1",
        ) + extra

    @Test
    fun mediaAndStyleDefaultToMissing() {
        val parsed = parsePlayArgs(base())
        assertEquals("g1", parsed.gameId)
        assertNull(parsed.coverPath)
        assertNull(parsed.backgroundPath)
        assertEquals(emptyMap(), parsed.colors)
        assertNull(parsed.fontRegular)
        assertNull(parsed.fontSemibold)
    }

    @Test
    fun mediaAndStyleParsed() {
        val parsed = parsePlayArgs(
            base(
                mapOf(
                    "coverPath" to "/cache/cover.jpg",
                    "backgroundPath" to "/cache/bg.jpg",
                    "colors" to mapOf("surface" to 4278190080L, "text" to 4294967295),
                    "fontAsset" to mapOf("regular" to "fonts/a.ttf", "semibold" to "fonts/b.ttf"),
                ),
            ),
        )
        assertEquals("/cache/cover.jpg", parsed.coverPath)
        assertEquals("/cache/bg.jpg", parsed.backgroundPath)
        assertEquals(mapOf("surface" to 4278190080.toInt(), "text" to 4294967295.toInt()), parsed.colors)
        assertEquals("fonts/a.ttf", parsed.fontRegular)
        assertEquals("fonts/b.ttf", parsed.fontSemibold)
    }

    @Test
    fun blankMediaAndBrokenColorsAreMissing() {
        val parsed = parsePlayArgs(
            base(
                mapOf(
                    "coverPath" to "  ",
                    "colors" to mapOf("surface" to "red", "text" to 7, 9 to 9),
                    "fontAsset" to "fonts/a.ttf",
                ),
            ),
        )
        assertNull(parsed.coverPath)
        assertNull(parsed.backgroundPath)
        assertEquals(mapOf("text" to 7), parsed.colors)
        assertNull(parsed.fontRegular)
        assertNull(parsed.fontSemibold)
    }
}
