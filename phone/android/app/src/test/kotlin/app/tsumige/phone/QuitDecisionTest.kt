/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class QuitDecisionTest {
    @Test
    fun endBeforeAnswerIsQuit() {
        val decision = QuitDecision()
        assertTrue(decision.onQuitConfirmed())
        assertTrue(
            decision.quitRequested,
            "an end now must count as quit: the answer has not arrived",
        )
        decision.onPlayEnded()
        assertFalse(decision.quitRequested)
    }

    @Test
    fun answerAfterEndChangesNothing() {
        val decision = QuitDecision()
        assertTrue(decision.onQuitConfirmed())
        decision.onPlayEnded()
        assertFalse(decision.onAnswer(true))
        assertFalse(decision.onAnswer(false))
        assertFalse(decision.onAnswerTimeout())
        assertFalse(decision.onCloseTimeout())
        assertFalse(decision.quitRequested)
    }

    @Test
    fun falseThenLaterEndIsEnded() {
        val decision = QuitDecision()
        assertTrue(decision.onQuitConfirmed())
        assertTrue(decision.onAnswer(false))
        assertFalse(
            decision.quitRequested,
            "after a false answer a later end must not count as quit",
        )
        assertFalse(decision.onCloseTimeout())
        decision.onPlayEnded()
    }

    @Test
    fun confirmedThenCloseTimeoutClosesOnce() {
        val decision = QuitDecision()
        assertTrue(decision.onQuitConfirmed())
        assertTrue(decision.onAnswer(true))
        assertTrue(decision.quitRequested)
        assertTrue(decision.onCloseTimeout())
        assertFalse(decision.onCloseTimeout())
        assertFalse(decision.quitRequested)
    }

    @Test
    fun retryAfterFalseAnsweredTrue() {
        val decision = QuitDecision()
        assertTrue(decision.onQuitConfirmed())
        assertTrue(decision.onAnswer(false))
        assertTrue(
            decision.onQuitConfirmed(),
            "pressing Quit again after a false answer must ask again",
        )
        assertTrue(decision.onAnswer(true))
        assertTrue(decision.quitRequested)
    }

    @Test
    fun lateAnswerFromFirstAttemptChangesNothing() {
        val decision = QuitDecision()
        assertTrue(decision.onQuitConfirmed())
        val first = decision.attempt
        assertTrue(decision.onAnswerTimeout())
        assertTrue(decision.onQuitConfirmed())
        val second = decision.attempt
        assertTrue(first != second)
        assertFalse(
            decision.onAnswer(true, first),
            "a late answer from the first attempt must change nothing",
        )
        assertTrue(decision.quitRequested)
        assertTrue(decision.onAnswer(true, second))
        assertTrue(decision.quitRequested)
    }

    @Test
    fun oldTimerDoesNotTouchNewPlay() {
        val old = QuitDecision()
        assertTrue(old.onQuitConfirmed())
        assertTrue(old.onAnswer(true))
        old.onPlayEnded()

        val next = QuitDecision()
        assertTrue(next.onQuitConfirmed())

        assertFalse(old.onCloseTimeout())
        assertFalse(old.onAnswerTimeout())
        assertFalse(old.quitRequested)
        assertTrue(
            next.quitRequested,
            "the old play timing out must not clear the new play",
        )
    }
}
