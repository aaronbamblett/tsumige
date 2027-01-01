/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

import com.limelight.TsumigeKeys
import kotlin.test.Test
import kotlin.test.assertEquals

class TsumigeKeysTest {
    @Test
    fun roundTripKeepsOrder() {
        val keys = TsumigeKeys.parse("M,Ctrl,Esc")
        assertEquals(listOf("M", "Ctrl", "Esc"), keys.map { it.label })
        assertEquals("M,Ctrl,Esc", TsumigeKeys.format(keys))
    }

    @Test
    fun dropsUnknownAndSeventhKey() {
        assertEquals(listOf("M", "Esc"), TsumigeKeys.parse("M,Bogus,Esc").map { it.label })
        val six = TsumigeKeys.parse("A,B,C,D,E,F")
        assertEquals(listOf("A", "B", "C", "D", "E", "F"), six.map { it.label })
        assertEquals("A,B,C,D,E,F,G", TsumigeKeys.format(six + TsumigeKeys.parse("G")))
    }
}
