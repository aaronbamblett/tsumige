/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

// One press, one attempt: only the latest attempt can change the outcome.
class QuitDecision {
    private var ended = false
    private var currentAttempt = 0
    private var waiting = false
    private var confirmed = false

    @get:Synchronized
    val quitRequested: Boolean
        get() = !ended && (waiting || confirmed)

    @get:Synchronized
    val attempt: Int
        get() = currentAttempt

    @Synchronized
    fun onQuitConfirmed(): Boolean {
        if (ended) {
            return false
        }
        currentAttempt += 1
        waiting = true
        confirmed = false
        return true
    }

    @Synchronized
    fun onAnswer(answer: Boolean, attemptId: Int = currentAttempt): Boolean {
        if (ended || attemptId != currentAttempt || !waiting) {
            return false
        }
        waiting = false
        confirmed = answer
        return true
    }

    @Synchronized
    fun onAnswerTimeout(attemptId: Int = currentAttempt): Boolean {
        if (ended || attemptId != currentAttempt || !waiting) {
            return false
        }
        waiting = false
        confirmed = false
        return true
    }

    @Synchronized
    fun onCloseTimeout(attemptId: Int = currentAttempt): Boolean {
        if (ended || attemptId != currentAttempt || !confirmed) {
            return false
        }
        confirmed = false
        return true
    }

    @Synchronized
    fun onPlayEnded() {
        ended = true
        waiting = false
        confirmed = false
    }
}
