package app.openfamily.wear

import app.openfamily.wear.data.Snapshot.CommandResult
import app.openfamily.wear.logic.AnswerLog
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.CommandTracker
import app.openfamily.wear.logic.CommandTracker.Slot
import app.openfamily.wear.logic.Commands
import app.openfamily.wear.logic.Commands.Cmd
import app.openfamily.wear.logic.SosFlow
import app.openfamily.wear.logic.SosMemory
import app.openfamily.wear.logic.SosState
import app.openfamily.wear.logic.SosState.Phase
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The SOS without any screen: nothing here composes, as when the app has been stopped. */
@OptIn(ExperimentalCoroutinesApi::class)
class SosFlowTest {
    private class Watch(private val test: TestScope) {
        /** Time the watch slept: the clock goes on, timers do not. */
        var slept = 0L
        var awake = false
        var alarms = 0
        var phones = 1
        val log = AnswerLog()
        val sent = mutableListOf<Commands.Built>()
        private val now = { 1_000_000L + test.testScheduler.currentTime + slept }
        /** Everything that ends with the process. */
        private var process = newProcess()
        private fun newProcess() = CoroutineScope(test.backgroundScope.coroutineContext + Job(test.backgroundScope.coroutineContext[Job]))
        var tracker = CommandTracker(process, log.answers, now) { sent += it; phones }
            private set
        /** What the watch has stored; it outlives the process. */
        var stored: CommandStatus? = null
        private val memory = object : SosMemory {
            override fun read() = stored
            override fun write(open: CommandStatus?) { stored = open }
        }
        var flow = SosFlow(process, tracker, now, { awake = it }, { alarms++ }, memory)
            private set

        /** The system ended the process: all that is left is what was stored. */
        fun restart() {
            process.cancel()
            process = newProcess()
            tracker = CommandTracker(process, log.answers, now) { sent += it; phones }
            flow = SosFlow(process, tracker, now, { awake = it }, { alarms++ }, memory)
        }

        val phase get() = flow.state.value.phase
        val status get() = tracker.status(Slot.Sos).value
        fun arm() { flow.hold(SosState.HOLD_MS); assertEquals(Phase.Countdown, phase) }
        fun pass(ms: Long) = test.advanceTimeBy(ms)
        fun answer(n: Int, ok: Boolean = true) = log.add(CommandResult(JSONObject(String(sent[n].bytes)).getString("id"), "sos", ok, 0, ""))
    }

    private fun watch(block: suspend TestScope.(Watch) -> Unit) = runTest(UnconfinedTestDispatcher()) { block(Watch(this)) }

    @Test fun sendsOnTimeWithoutAScreen() = watch { w ->
        w.arm()
        assertTrue(w.awake)
        w.pass(4_900)
        assertEquals(0, w.sent.size)
        assertEquals(1, w.flow.state.value.secondsLeft)
        w.pass(200)
        assertEquals(1, w.sent.size)
        assertEquals(CommandStatus.Sending(Cmd.Sos), w.status)
        assertTrue("awake until the answer", w.awake)
        w.answer(0)
        assertFalse(w.awake)
    }

    @Test fun aCountdownTheWatchSleptThroughIsNeverSent() = watch { w ->
        w.arm()
        w.pass(2_500)
        w.slept = 3_600_000
        w.pass(60_000)
        assertEquals(0, w.sent.size)
        assertEquals(Phase.Interrupted, w.phase)
        assertFalse(w.awake)
        w.flow.opened()
        assertEquals("the screen still says so", Phase.Interrupted, w.phase)
        w.flow.retry()
        assertEquals(Phase.Idle, w.phase)
    }

    @Test fun cancelAndGoingBackStopTheCountdown() = watch { w ->
        w.arm()
        w.pass(3_000)
        w.flow.cancel()
        w.arm()
        w.pass(3_000)
        w.flow.leave()
        w.pass(60_000)
        assertEquals(0, w.sent.size)
        assertEquals(Phase.Idle, w.phase)
        assertFalse(w.awake)
    }

    @Test fun goingBackAfterSendingKeepsTheSos() = watch { w ->
        w.arm()
        w.pass(5_100)
        w.flow.leave()
        w.flow.opened()
        assertEquals(Phase.Sending, w.phase)
        w.answer(0)
        assertEquals(CommandStatus.Sent(Cmd.Sos), w.status)
    }

    @Test fun anOldResultIsNotShownAgain() = watch { w ->
        w.arm()
        w.pass(5_100)
        w.answer(0)
        w.flow.opened()
        assertEquals(Phase.Sending, w.phase)
        w.slept = 24 * 3_600_000L
        w.flow.opened()
        assertEquals(Phase.Idle, w.phase)
        assertEquals(CommandStatus.Idle, w.status)
    }

    @Test fun anSosStillOnItsWayIsNotDismissed() = watch { w ->
        w.arm()
        w.pass(5_100)
        w.slept = 3_600_000
        w.flow.opened()
        assertEquals(CommandStatus.Sending(Cmd.Sos), w.status)
    }

    @Test fun aLateYesStopsTheSecondCountdown() = watch { w ->
        w.arm()
        w.pass(5_100 + CommandTracker.ANSWER_TIMEOUT_MS)
        assertEquals(CommandStatus.NoAnswer(Cmd.Sos), w.status)
        w.flow.retry()
        w.arm()
        w.pass(2_000)
        w.answer(0)
        assertEquals(Phase.Sending, w.phase)
        assertEquals(CommandStatus.Sent(Cmd.Sos), w.status)
        w.pass(30_000)
        assertEquals("no second SOS", 1, w.sent.size)
        assertFalse(w.awake)
        w.flow.done()
        assertEquals(Phase.Idle, w.phase)
    }

    @Test fun withoutALateYesTheSecondOneGoesOut() = watch { w ->
        w.arm()
        w.pass(5_100 + CommandTracker.ANSWER_TIMEOUT_MS)
        w.flow.retry()
        w.arm()
        w.pass(5_100)
        assertEquals(2, w.sent.size)
        assertEquals(CommandStatus.Sending(Cmd.Sos), w.status)
    }

    @Test fun theYesToAnEarlierSosIsNotTheResultOfOneThatWasCutOff() = watch { w ->
        w.arm()
        w.pass(5_100)
        w.answer(0)
        w.flow.done()
        w.arm()
        w.slept = 60_000
        w.pass(1_100)
        assertEquals(Phase.Interrupted, w.phase)
        w.flow.retry()
        w.pass(60_000)
        assertEquals(Phase.Idle, w.phase)
        assertEquals(CommandStatus.Idle, w.status)
        assertEquals(1, w.sent.size)
    }

    @Test fun aFailedSosAlarmsAndIsShownUntilItIsAnswered() = watch { w ->
        for (phones in listOf(0, 1)) {
            w.phones = phones
            w.alarms = 0
            w.arm()
            w.pass(5_100 + CommandTracker.ANSWER_TIMEOUT_MS)
            assertEquals(1, w.alarms)
            val failed = w.status
            assertTrue("$failed", if (phones == 0) failed is CommandStatus.NotSent else failed is CommandStatus.NoAnswer)
            w.slept += 3_600_000
            w.flow.leave()
            w.flow.opened()
            assertTrue(w.flow.unsettled)
            assertEquals(Phase.Sending, w.phase)
            assertEquals(failed, w.status)
            w.flow.retry()
            assertFalse(w.flow.unsettled)
            assertEquals(Phase.Idle, w.phase)
        }
    }

    @Test fun aCutOffCountdownAlarmsAndOutlivesTheScreen() = watch { w ->
        w.arm()
        w.slept = 60_000
        w.pass(1_100)
        assertEquals(1, w.alarms)
        w.flow.leave()
        assertEquals(Phase.Interrupted, w.phase)
        assertTrue(w.flow.unsettled)
    }

    @Test fun aSentOrCancelledSosDoesNotAlarm() = watch { w ->
        w.arm()
        w.flow.cancel()
        w.arm()
        w.pass(5_100)
        w.answer(0)
        w.pass(60_000)
        assertEquals(0, w.alarms)
        assertFalse(w.flow.unsettled)
    }

    @Test fun aFailedSosOutlivesTheProcessUntilItIsAnswered() = watch { w ->
        for (phones in listOf(0, 1)) {
            w.phones = phones
            w.arm()
            w.pass(5_100 + CommandTracker.ANSWER_TIMEOUT_MS)
            val failed = w.status
            w.slept += 3_600_000
            w.restart()
            w.flow.opened()
            assertTrue(w.flow.unsettled)
            assertEquals(Phase.Sending, w.phase)
            assertEquals(failed, w.status)
            w.flow.retry()
            w.restart()
            assertFalse(w.flow.unsettled)
            assertEquals(Phase.Idle, w.phase)
        }
    }

    @Test fun aProcessThatEndsDuringAnSosSaysSo() = watch { w ->
        w.arm()
        w.pass(2_000)
        w.restart()
        w.pass(60_000)
        assertEquals("nothing is sent late", 0, w.sent.size)
        assertEquals(CommandStatus.NotSent(Cmd.Sos, SosFlow.CUT_OFF), w.status)
        w.flow.done()
        w.arm()
        w.pass(5_100)
        w.restart()
        assertEquals(CommandStatus.NoAnswer(Cmd.Sos), w.status)
    }

    @Test fun aSentOrCancelledSosIsNotKept() = watch { w ->
        w.arm()
        w.flow.cancel()
        w.restart()
        assertEquals(Phase.Idle, w.phase)
        w.arm()
        w.pass(5_100 + CommandTracker.ANSWER_TIMEOUT_MS)
        w.answer(0)
        w.restart()
        assertFalse(w.flow.unsettled)
        assertEquals(CommandStatus.Idle, w.status)
    }
}
