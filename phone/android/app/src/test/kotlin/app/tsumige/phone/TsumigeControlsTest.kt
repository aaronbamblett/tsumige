/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

import com.limelight.TsumigeControls
import com.limelight.nvstream.input.ControllerPacket
import kotlin.test.Test
import kotlin.test.assertEquals

class TsumigeControlsTest {
    @Test
    fun middleGivesZero() {
        assertEquals(0, TsumigeControls.dpadFlags(69f, 69f, 138f))
    }

    @Test
    fun fourDirections() {
        assertEquals(ControllerPacket.UP_FLAG, TsumigeControls.dpadFlags(69f, 10f, 138f))
        assertEquals(ControllerPacket.DOWN_FLAG, TsumigeControls.dpadFlags(69f, 128f, 138f))
        assertEquals(ControllerPacket.LEFT_FLAG, TsumigeControls.dpadFlags(10f, 69f, 138f))
        assertEquals(ControllerPacket.RIGHT_FLAG, TsumigeControls.dpadFlags(128f, 69f, 138f))
    }

    @Test
    fun fourDiagonals() {
        assertEquals(
            ControllerPacket.UP_FLAG or ControllerPacket.LEFT_FLAG,
            TsumigeControls.dpadFlags(10f, 10f, 138f),
        )
        assertEquals(
            ControllerPacket.UP_FLAG or ControllerPacket.RIGHT_FLAG,
            TsumigeControls.dpadFlags(128f, 10f, 138f),
        )
        assertEquals(
            ControllerPacket.DOWN_FLAG or ControllerPacket.LEFT_FLAG,
            TsumigeControls.dpadFlags(10f, 128f, 138f),
        )
        assertEquals(
            ControllerPacket.DOWN_FLAG or ControllerPacket.RIGHT_FLAG,
            TsumigeControls.dpadFlags(128f, 128f, 138f),
        )
    }

    @Test
    fun outsideCrossStillCounts() {
        assertEquals(
            ControllerPacket.UP_FLAG or ControllerPacket.LEFT_FLAG,
            TsumigeControls.dpadFlags(0f, 0f, 138f),
        )
    }
}
