/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

import com.limelight.TsumigeTouch
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class TsumigeTouchTest {
    private fun touches(): TsumigeTouch =
        TsumigeTouch().apply {
            setViewSize(800, 450)
            setTouchSlop(8)
        }

    private fun downs(actions: List<TsumigeTouch.Action>): List<TsumigeTouch.Button> =
        actions.filterIsInstance<TsumigeTouch.Button>().filter { it.down }

    private fun ups(actions: List<TsumigeTouch.Action>): List<TsumigeTouch.Button> =
        actions.filterIsInstance<TsumigeTouch.Button>().filter { !it.down }

    private fun fingers(vararg each: Triple<Int, Float, Float>): List<TsumigeTouch.Finger> =
        each.map { (id, x, y) -> TsumigeTouch.Finger(id, x, y) }

    @Test
    fun tapSendsNudgeThenClickAndUpFollowsOnTimer() {
        val t = touches()
        assertTrue(t.down(1, 100f, 100f, 1000).isEmpty())
        val lifted = t.up(1, 102f, 101f, 1050)
        val moves = lifted.filterIsInstance<TsumigeTouch.Move>()
        assertEquals(listOf(101, 100), listOf(moves[0].x, moves[0].y))
        assertEquals(listOf(100, 100), listOf(moves[1].x, moves[1].y))
        assertEquals(listOf(TsumigeTouch.BUTTON_LEFT), downs(lifted).map { it.button })
        assertTrue(ups(lifted).isEmpty())
        assertEquals(1150, t.nextDeadline())
        val later = t.advanceTime(1150)
        assertEquals(listOf(TsumigeTouch.BUTTON_LEFT), ups(later).map { it.button })
        assertEquals(-1, t.nextDeadline())
    }

    @Test
    fun heldTapSendsRightClick() {
        val t = touches()
        assertTrue(t.down(1, 200f, 150f, 1000).isEmpty())
        assertTrue(t.advanceTime(1100).isEmpty())
        val fired = t.advanceTime(1650)
        val moves = fired.filterIsInstance<TsumigeTouch.Move>()
        assertEquals(listOf(201, 150), listOf(moves[0].x, moves[0].y))
        assertEquals(listOf(200, 150), listOf(moves[1].x, moves[1].y))
        assertEquals(listOf(TsumigeTouch.BUTTON_RIGHT), downs(fired).map { it.button })
        assertTrue(ups(fired).isEmpty())
        val lifted = t.up(1, 200f, 150f, 1700)
        assertEquals(listOf(TsumigeTouch.BUTTON_RIGHT), ups(lifted).map { it.button })
    }

    @Test
    fun moveCancelsLongPress() {
        val t = touches()
        t.down(1, 100f, 100f, 1000)
        t.moveAll(fingers(Triple(1, 200f, 100f)), 1100)
        assertTrue(t.advanceTime(2000).none { it is TsumigeTouch.Button && it.down })
    }

    @Test
    fun dragAt1xHoldsButtonAndMoves() {
        val t = touches()
        t.down(1, 100f, 100f, 1000)
        val drag = t.moveAll(fingers(Triple(1, 140f, 110f)), 1050)
        assertEquals(1, downs(drag).size)
        assertEquals(TsumigeTouch.BUTTON_LEFT, downs(drag)[0].button)
        assertTrue(drag.filterIsInstance<TsumigeTouch.Move>().isNotEmpty())
        assertTrue(ups(drag).isEmpty())
        val lifted = t.up(1, 140f, 110f, 1100)
        assertEquals(listOf(TsumigeTouch.BUTTON_LEFT), ups(lifted).map { it.button })
    }

    @Test
    fun pinchZoomsAroundMidpointAndClamps() {
        val t = touches()
        t.down(1, 300f, 200f, 1000)
        assertTrue(t.down(2, 500f, 200f, 1010).isEmpty())
        val decided = t.moveAll(fingers(Triple(1, 300f, 200f), Triple(2, 560f, 200f)), 1020)
        assertEquals(1.0f, decided.filterIsInstance<TsumigeTouch.Transform>().last().scale, 0.001f)
        val zoomed = t.moveAll(fingers(Triple(1, 300f, 200f), Triple(2, 690f, 200f)), 1021)
        val first = zoomed.filterIsInstance<TsumigeTouch.Transform>().last()
        assertEquals(1.5f, first.scale, 0.001f)
        assertEquals(-150f, first.tx, 1f)
        assertEquals(-100f, first.ty, 1f)
        val wide = t.moveAll(fingers(Triple(1, 300f, 200f), Triple(2, 1500f, 200f)), 1030)
        assertEquals(4.0f, wide.filterIsInstance<TsumigeTouch.Transform>().last().scale, 0.001f)
        val back = t.moveAll(fingers(Triple(1, 300f, 200f), Triple(2, 500f, 205f)), 1040)
        val clamped = back.filterIsInstance<TsumigeTouch.Transform>().last()
        assertEquals(1.0f, clamped.scale, 0.001f)
    }

    @Test
    fun pinchSnapsBelow105OnlyOnLift() {
        val t = touches()
        t.down(1, 300f, 200f, 1000)
        t.down(2, 500f, 200f, 1010)
        t.moveAll(fingers(Triple(1, 300f, 200f), Triple(2, 560f, 200f)), 1020)
        val midMove = t.moveAll(fingers(Triple(1, 300f, 200f), Triple(2, 565f, 200f)), 1021)
        val mid = midMove.filterIsInstance<TsumigeTouch.Transform>().last()
        assertTrue(mid.scale > 1.0f && mid.scale < 1.05f, "expected 1-1.05, was ${mid.scale}")
        val lifted = t.up(1, 300f, 200f, 1030)
        assertEquals(1.0f, lifted.filterIsInstance<TsumigeTouch.Transform>().last().scale, 0.001f)
        assertTrue(lifted.none { it is TsumigeTouch.Button })
        assertTrue(t.up(2, 565f, 200f, 1040).none { it is TsumigeTouch.Button })
    }

    @Test
    fun panLeavesNoGapAtEdges() {
        val t = touches()
        t.down(1, 350f, 200f, 1000)
        t.down(2, 450f, 200f, 1010)
        t.moveAll(fingers(Triple(1, 350f, 200f), Triple(2, 550f, 200f)), 1020)
        val zoomed = t.moveAll(fingers(Triple(1, 350f, 200f), Triple(2, 750f, 200f)), 1021)
        val zoom = zoomed.filterIsInstance<TsumigeTouch.Transform>().last()
        assertEquals(2.0f, zoom.scale, 0.001f)
        val panned = t.moveAll(fingers(Triple(1, -500f, -300f), Triple(2, -100f, -300f)), 1030)
        val end = panned.filterIsInstance<TsumigeTouch.Transform>().last()
        assertTrue(end.tx >= 800 - end.scale * 800 - 0.01f)
        assertTrue(end.ty >= 450 - end.scale * 450 - 0.01f)
        assertTrue(end.tx <= 0f)
        assertTrue(end.ty <= 0f)
        t.up(1, -500f, -300f, 1040)
        t.up(2, -100f, -300f, 1050)
    }

    private fun zoomToTwo(t: TsumigeTouch) {
        t.down(1, 350f, 200f, 1000)
        t.down(2, 450f, 200f, 1010)
        t.moveAll(fingers(Triple(1, 350f, 200f), Triple(2, 550f, 200f)), 1020)
        t.moveAll(fingers(Triple(1, 350f, 200f), Triple(2, 750f, 200f)), 1021)
        t.up(1, 350f, 200f, 1030)
        t.up(2, 750f, 200f, 1040)
    }

    @Test
    fun pinchLiftsSendNoClick() {
        val t = touches()
        t.down(1, 300f, 200f, 1000)
        t.down(2, 500f, 200f, 1010)
        val mid = t.moveAll(fingers(Triple(1, 300f, 200f), Triple(2, 690f, 200f)), 1020)
        assertTrue(downs(mid).isEmpty())
        assertTrue(t.up(1, 300f, 200f, 1030).none { it is TsumigeTouch.Button })
        assertTrue(t.up(2, 690f, 200f, 1040).none { it is TsumigeTouch.Button })
    }

    @Test
    fun tapWhileZoomedClicksOnceOnlyOnLifting() {
        val t = touches()
        zoomToTwo(t)
        assertTrue(t.down(3, 100f, 100f, 2000).isEmpty())
        assertTrue(t.advanceTime(2100).isEmpty())
        val lifted = t.up(3, 101f, 100f, 2150)
        assertEquals(1, downs(lifted).size)
        assertTrue(ups(lifted).isEmpty())
        val moves = lifted.filterIsInstance<TsumigeTouch.Move>()
        assertTrue(moves.size >= 2)
        assertEquals(TsumigeTouch.BUTTON_LEFT, downs(lifted)[0].button)
        val later = t.advanceTime(2250)
        assertEquals(1, ups(later).size)
    }

    @Test
    fun doubleTapClicksAtFirstSpot() {
        val t = touches()
        t.down(1, 100f, 100f, 1000)
        t.up(1, 100f, 100f, 1050)
        t.advanceTime(1150)
        t.down(1, 130f, 120f, 1200)
        val lifted = t.up(1, 130f, 120f, 1250)
        val moves = lifted.filterIsInstance<TsumigeTouch.Move>()
        assertEquals(listOf(100, 100), listOf(moves[1].x, moves[1].y))
        t.advanceTime(1350)

        // A slow lift still double-taps when the next touch-down is quick:
        // the gap is measured from the last lift to the next touch-down.
        val slow = touches()
        slow.down(1, 100f, 100f, 1000)
        slow.up(1, 100f, 100f, 1180)
        slow.advanceTime(1280)
        slow.down(1, 130f, 120f, 1300)
        val slowLifted = slow.up(1, 130f, 120f, 1480)
        val slowMoves = slowLifted.filterIsInstance<TsumigeTouch.Move>()
        assertEquals(listOf(100, 100), listOf(slowMoves[1].x, slowMoves[1].y))
        slow.advanceTime(1580)
    }

    @Test
    fun dragWhileZoomedSendsNoClick() {
        val t = touches()
        zoomToTwo(t)
        val seen = mutableListOf<TsumigeTouch.Action>()
        seen += t.down(3, 400f, 225f, 2000)
        seen += t.moveAll(fingers(Triple(3, 500f, 225f)), 2050)
        seen += t.moveAll(fingers(Triple(3, 600f, 225f)), 2100)
        seen += t.up(3, 600f, 225f, 2150)
        assertTrue(seen.none { it is TsumigeTouch.Button })
        assertTrue(seen.any { it is TsumigeTouch.Transform })
    }

    @Test
    fun secondFingerReleasesButton() {
        val t = touches()
        t.down(1, 100f, 100f, 1000)
        t.moveAll(fingers(Triple(1, 140f, 110f)), 1050)
        val second = t.down(2, 300f, 300f, 1120)
        assertEquals(listOf(TsumigeTouch.BUTTON_LEFT), ups(second).map { it.button })
    }

    @Test
    fun twoFingerVerticalDragScrollsAt1x() {
        val t = touches()
        t.down(1, 400f, 200f, 1000)
        t.down(2, 400f, 300f, 1010)
        assertTrue(t.moveAll(fingers(Triple(1, 400f, 206f), Triple(2, 400f, 300f)), 1020).isEmpty())
        assertTrue(t.moveAll(fingers(Triple(1, 400f, 206f), Triple(2, 400f, 308f)), 1030).isEmpty())
        assertTrue(t.moveAll(fingers(Triple(1, 400f, 212f), Triple(2, 400f, 308f)), 1040).isEmpty())
        val scrolled = t.moveAll(fingers(Triple(1, 400f, 212f), Triple(2, 400f, 328f)), 1050)
        val scrolls = scrolled.filterIsInstance<TsumigeTouch.Scroll>()
        assertEquals(1, scrolls.size)
        assertEquals(60, scrolls[0].amount)
        assertTrue(
            t.moveAll(fingers(Triple(1, 400f, 232f), Triple(2, 400f, 328f)), 1060).none {
                it is TsumigeTouch.Scroll
            },
        )
    }

    @Test
    fun disablingPanZoomReturnsTo1xAndLocksZoom() {
        val t = touches()
        zoomToTwo(t)
        val reset = t.setPanZoomEnabled(false)
        assertEquals(1, reset.filterIsInstance<TsumigeTouch.Transform>().size)
        assertEquals(1.0f, reset.filterIsInstance<TsumigeTouch.Transform>()[0].scale)
        t.down(5, 300f, 200f, 3000)
        t.down(6, 500f, 200f, 3010)
        assertTrue(
            t.moveAll(fingers(Triple(5, 300f, 200f), Triple(6, 600f, 200f)), 3020).none {
                it is TsumigeTouch.Transform
            },
        )
        val back = t.setPanZoomEnabled(true)
        assertTrue(back.isEmpty())
    }

    @Test
    fun slowPinchInOnePercentStepsStillZooms() {
        val t = touches()
        t.down(1, 300f, 200f, 1000)
        t.down(2, 500f, 200f, 1010)
        var x = 500f
        var last: List<TsumigeTouch.Action> = emptyList()
        repeat(220) {
            x += 1f
            last = t.moveAll(fingers(Triple(1, 300f, 200f), Triple(2, x, 200f)), 1020L + it)
        }
        val scales = last.filterIsInstance<TsumigeTouch.Transform>().map { it.scale }
        assertTrue(scales.isNotEmpty())
        assertTrue(scales.last() > 1.5f, "slow pinch stuck at ${scales.last()}")
    }

    @Test
    fun panZoomedForASecondSendsNoRightClick() {
        val t = touches()
        zoomToTwo(t)
        t.down(3, 400f, 225f, 2000)
        t.moveAll(fingers(Triple(3, 500f, 225f)), 2050)
        val held = t.advanceTime(3050)
        assertTrue(
            held.none { it is TsumigeTouch.Button && it.down },
            "panning zoomed picture held a button: $held",
        )
        t.up(3, 500f, 225f, 3100)
    }

    @Test
    fun panAndReturnSendsNoClick() {
        val t = touches()
        zoomToTwo(t)
        t.down(3, 400f, 225f, 2000)
        t.moveAll(fingers(Triple(3, 500f, 225f)), 2050)
        t.moveAll(fingers(Triple(3, 400f, 225f)), 2100)
        val lifted = t.up(3, 400f, 225f, 2150)
        assertTrue(
            lifted.none { it is TsumigeTouch.Button },
            "pan-and-return clicked: $lifted",
        )
    }

    @Test
    fun secondTapAfter50msReleasesFirstClick() {
        val t = touches()
        t.down(1, 100f, 100f, 1000)
        t.up(1, 102f, 101f, 1050)
        val reopened = t.down(1, 110f, 105f, 1100)
        assertEquals(
            listOf(TsumigeTouch.BUTTON_LEFT),
            ups(reopened).map { it.button },
        )
        val lifted = t.up(1, 110f, 105f, 1150)
        assertEquals(1, downs(lifted).size)
        val flushed = t.advanceTime(1250)
        assertEquals(listOf(TsumigeTouch.BUTTON_LEFT), ups(flushed).map { it.button })
    }

    @Test
    fun zoomedTapHoldsButtonFor100ms() {
        val t = touches()
        zoomToTwo(t)
        t.down(3, 100f, 100f, 2000)
        val lifted = t.up(3, 101f, 100f, 2150)
        assertEquals(1, downs(lifted).size)
        assertTrue(ups(lifted).isEmpty(), "zoomed click released at once: $lifted")
        val later = t.advanceTime(2250)
        assertEquals(listOf(TsumigeTouch.BUTTON_LEFT), ups(later).map { it.button })
    }

    @Test
    fun wholeMoveEventArrivesInOneCall() {
        val method = TsumigeTouch::class.java.methods.firstOrNull { it.name == "moveAll" }
        assertTrue(method != null, "no single call for a whole move event")
        val t = touches()
        t.down(1, 300f, 200f, 1000)
        t.down(2, 500f, 200f, 1010)
        val both = t.moveAll(fingers(Triple(1, 300f, 200f), Triple(2, 690f, 200f)), 1020)
        assertTrue(both.any { it is TsumigeTouch.Transform })
    }

    @Test
    fun leftoverFingerAfterTwoFingerTapClicksNothing() {
        val t = touches()
        t.down(1, 300f, 200f, 1000)
        t.down(2, 500f, 200f, 1010)
        t.up(1, 300f, 200f, 1020)
        val lifted = t.up(2, 500f, 200f, 1030)
        assertTrue(
            lifted.none { it is TsumigeTouch.Button },
            "leftover finger clicked: $lifted",
        )
    }

    @Test
    fun nudgeStaysInsideView() {
        val t = touches()
        t.down(1, 800f, 10f, 1000)
        val lifted = t.up(1, 800f, 10f, 1050)
        val moves = lifted.filterIsInstance<TsumigeTouch.Move>()
        assertEquals(799, moves[0].x)
        assertEquals(800, moves[1].x)
    }
}
