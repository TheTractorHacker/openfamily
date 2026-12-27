package app.openfamily.wear.shots

import android.app.Application
import android.os.Looper
import android.os.SystemClock
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.onNodeWithText
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ApplicationProvider
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.CommandTracker.Slot
import app.openfamily.wear.logic.SosState
import app.openfamily.wear.ui.SosScreen
import app.openfamily.wear.ui.WearApp
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import java.time.Duration

/** The real SOS screen, view model and [app.openfamily.wear.data.CommandCenter]; there is no phone to send to. */
class SosScreenTest : WatchShots() {
    private val vm by lazy { WearViewModel(ApplicationProvider.getApplicationContext<Application>()) }

    /** The SOS belongs to the process, so to all tests here. */
    @After fun forget() = compose.runOnUiThread { vm.sos.done() }

    private fun pass(ms: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))

    private fun draw() = repeat(5) { compose.mainClock.advanceTimeBy(100); compose.waitForIdle() }

    private fun arm() {
        compose.runOnUiThread { vm.sos.hold(SosState.HOLD_MS) }
        draw()
        compose.onNodeWithText("Sending SOS in").assertIsDisplayed()
    }

    /** Crown pressed or screen off: the countdown goes on, the SOS is tried on time, not when the app is opened again. */
    @Test fun theCountdownDoesNotNeedTheScreen() = shot("gesture/stopped", act = {
        arm()
        activity.moveToState(Lifecycle.State.CREATED)
        pass(5_500)
        assertEquals(SosState.Phase.Sending, vm.sos.state.value.phase)
        val status = vm.commands.status(Slot.Sos).value
        println("SOS after the stop: $status")
        assertTrue(status != CommandStatus.Idle)
        activity.moveToState(Lifecycle.State.RESUMED)
        draw()
        // Without Google Play services the hand-over fails or never ends.
        compose.onNodeWithText(if (vm.commands.status(Slot.Sos).value is CommandStatus.Sending) "Sending..." else "SOS not sent").assertIsDisplayed()
    }) { SosScreen(vm) {} }

    /** The activity was destroyed and the app starts at home: the countdown must go on, and be on screen. */
    @Test fun openedAnewDuringTheCountdown() {
        compose.runOnUiThread { vm.sos.hold(SosState.HOLD_MS) }
        shot("gesture/reopened", settleMs = 500, act = {
            draw()
            compose.onNodeWithText("Sending SOS in").assertIsDisplayed()
            assertEquals(SosState.Phase.Countdown, vm.sos.state.value.phase)
        }) { WearApp(vm) {} }
    }

    @Test fun openedAnewAfterAFailure() {
        compose.runOnUiThread { vm.sos.hold(SosState.HOLD_MS) }
        SystemClock.setCurrentTimeMillis(SystemClock.uptimeMillis() + 3_600_000)
        pass(10)
        shot("gesture/reopenedFailed", act = {
            draw()
            compose.onNodeWithText("SOS not sent").assertIsDisplayed()
        }) { WearApp(vm) {} }
    }

    @Test fun aCountdownSleptThroughIsNotSent() = shot("gesture/slept", act = {
        arm()
        activity.moveToState(Lifecycle.State.CREATED)
        // The clock jumps without the timers running in between.
        SystemClock.setCurrentTimeMillis(SystemClock.uptimeMillis() + 3_600_000)
        pass(10)
        assertEquals(SosState.Phase.Interrupted, vm.sos.state.value.phase)
        assertEquals(CommandStatus.Idle, vm.commands.status(Slot.Sos).value)
        activity.moveToState(Lifecycle.State.RESUMED)
        draw()
        compose.onNodeWithText("SOS not sent").assertIsDisplayed()
    }) { SosScreen(vm) {} }
}
