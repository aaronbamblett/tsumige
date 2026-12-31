/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

package app.tsumige.phone

/**
 * Quit state for one `play` call. Pure logic, no Android types.
 *
 * The flag goes up when the user confirms Quit and stays up while the
 * answer is pending or true, so any end of this stream in between counts
 * as `quit`. Once this play has ended every later answer and timer is
 * stale and changes nothing, so an old quit can never touch a new game.
 */
class QuitDecision {
    private enum class Phase { IDLE, WAITING, CONFIRMED, DONE }

    private var phase = Phase.IDLE

    @get:Synchronized
    val quitRequested: Boolean
        get() = phase == Phase.WAITING || phase == Phase.CONFIRMED

    @Synchronized
    fun onQuitConfirmed(): Boolean {
        if (phase != Phase.IDLE) {
            return false
        }
        phase = Phase.WAITING
        return true
    }

    @Synchronized
    fun onAnswer(confirmed: Boolean): Boolean {
        if (phase != Phase.WAITING) {
            return false
        }
        phase = if (confirmed) Phase.CONFIRMED else Phase.DONE
        return true
    }

    @Synchronized
    fun onAnswerTimeout(): Boolean {
        if (phase != Phase.WAITING) {
            return false
        }
        phase = Phase.DONE
        return true
    }

    @Synchronized
    fun onCloseTimeout(): Boolean {
        if (phase != Phase.CONFIRMED) {
            return false
        }
        phase = Phase.DONE
        return true
    }

    @Synchronized
    fun onPlayEnded() {
        phase = Phase.DONE
    }
}
