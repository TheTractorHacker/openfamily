package app.openfamily.wear.shots

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performTouchInput
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.Sos
import app.openfamily.wear.logic.SosState
import app.openfamily.wear.ui.SosContent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The hold gesture on the drawn screen. Runs with the screenshots (`-Pshots`), which have the same set-up. */
class SosHoldTest : WatchShots() {
    private var st by mutableStateOf(SosState())
    private val button = Offset(198f, 128f)

    private fun screen(name: String, act: () -> Unit) = shot("gesture/$name", settleMs = 100, act = act) {
        SosContent(
            st.phase, st.secondsLeft, CommandStatus.Idle, { st.holdMs.toFloat() / SosState.HOLD_MS },
            onHold = { st = Sos.hold(st, it); st }, onRelease = { st = Sos.release(st) }, onCancel = {}, onRetry = {}, onDone = {},
        )
    }

    private fun pass(ms: Long) = repeat((ms / 50).toInt()) {
        compose.mainClock.advanceTimeBy(50)
        compose.waitForIdle()
    }

    @Test fun lettingGoEarlyArmsNothing() = screen("released") {
        compose.onRoot().performTouchInput { down(button) }
        pass(800)
        assertEquals(SosState.Phase.Holding, st.phase)
        // The test clock rounds every step up to a whole frame.
        assertTrue("held ${st.holdMs}", st.holdMs in 500..1_100)
        compose.onRoot().performTouchInput { up() }
        pass(1_500)
        assertEquals(SosState(), st)
    }

    /** The button grows under the finger, and a finger never lies quite still. */
    @Test fun aFingerThatSlipsKeepsHolding() = screen("slipped") {
        compose.onRoot().performTouchInput { down(button) }
        pass(500)
        compose.onRoot().performTouchInput { moveTo(button + Offset(30f, 45f)) }
        pass(300)
        compose.onRoot().performTouchInput { moveTo(button + Offset(70f, 10f)) }
        pass(1_000)
        assertEquals(SosState.Phase.Countdown, st.phase)
        compose.onRoot().performTouchInput { up() }
        pass(100)
        assertEquals(SosState.Phase.Countdown, st.phase)
    }
}
