package app.openfamily.wear

import app.openfamily.wear.data.Snapshot.CommandResult
import app.openfamily.wear.logic.AnswerLog
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.CommandTracker
import app.openfamily.wear.logic.CommandTracker.Slot
import app.openfamily.wear.logic.Commands
import app.openfamily.wear.logic.Commands.Cmd
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The answers here are the ones the phone app sends (watch_bridge.dart, WatchListenerService.kt). */
@OptIn(ExperimentalCoroutinesApi::class)
class CommandTrackerTest {
    private class Phone(test: TestScope) {
        var phones = 1
        var hangs = false
        val log = AnswerLog()
        val sent = mutableListOf<Commands.Built>()
        private var now = 1_000_000L
        private val start = test.testScheduler.currentTime
        val tracker = CommandTracker(test.backgroundScope, log.answers, { now + test.testScheduler.currentTime - start }) { sent += it; if (hangs) awaitCancellation(); phones }

        fun answer(n: Int, ok: Boolean, message: String = "", cmd: String? = null, from: String = "phone") {
            val o = JSONObject(String(sent[n].bytes))
            log.add(CommandResult(o.getString("id"), cmd ?: o.getString("cmd"), ok, 0, message), from)
        }
        fun sos() = tracker.send(Slot.Sos, Cmd.Sos)
        fun checkIn() = tracker.send(Slot.CheckIn, Cmd.CheckIn)
        val checkIn get() = tracker.status(Slot.CheckIn).value
        val sos get() = tracker.status(Slot.Sos).value
    }

    private fun phone(block: suspend TestScope.(Phone) -> Unit) = runTest(UnconfinedTestDispatcher()) { block(Phone(this)) }

    private val sentSos = CommandStatus.Sent(Cmd.Sos)
    private val sending = CommandStatus.Sending(Cmd.Sos)
    private val noAnswer = CommandStatus.NoAnswer(Cmd.Sos)
    private val timeout = CommandTracker.ANSWER_TIMEOUT_MS + 1

    @Test fun answerToAnotherCommandNeverShowsAsSosSent() = phone { p ->
        p.tracker.send(Slot.CheckIn, Cmd.CheckIn)
        p.sos()
        p.answer(0, ok = true)
        assertEquals(sending, p.sos)
        assertEquals(CommandStatus.Sent(Cmd.CheckIn), p.tracker.status(Slot.CheckIn).value)
        advanceTimeBy(timeout)
        assertEquals(noAnswer, p.sos)
    }

    @Test fun failureOfAnotherCommandDoesNotTouchTheSos() = phone { p ->
        p.sos()
        p.answer(0, ok = true)
        p.tracker.send(Slot.Ack, Cmd.Ack, "a1")
        p.answer(1, ok = false, message = "Too fast. Try again.")
        assertEquals(sentSos, p.sos)
        assertEquals(CommandStatus.NotSent(Cmd.Ack, "Too fast. Try again."), p.tracker.status(Slot.Ack).value)
    }

    @Test fun answerWithTheRightIdButAnotherCommandIsIgnored() = phone { p ->
        p.sos()
        p.answer(0, ok = true, cmd = "checkin")
        assertEquals(sending, p.sos)
    }

    @Test fun bothAnswersCountWhenTheyArriveTogether() = phone { p ->
        p.sos()
        p.tracker.send(Slot.Reply, Cmd.Reply, "omw")
        p.answer(0, ok = true)
        p.answer(1, ok = true)
        assertEquals(sentSos, p.sos)
        assertEquals(CommandStatus.Sent(Cmd.Reply, "omw"), p.tracker.status(Slot.Reply).value)
    }

    @Test fun noPhoneIsNotSent() = phone { p ->
        p.phones = 0
        p.sos()
        assertEquals(CommandStatus.NotSent(Cmd.Sos), p.sos)
    }

    @Test fun directRefusalWithoutCommandNameIsNotSent() = phone { p ->
        p.sos()
        p.answer(0, ok = false, message = "Open Orbitly on your phone first.", cmd = "")
        assertEquals(CommandStatus.NotSent(Cmd.Sos, "Open Orbitly on your phone first."), p.sos)
    }

    @Test fun failureThatMayHaveReachedTheServerIsNoAnswer() = phone { p ->
        p.sos()
        p.answer(0, ok = false, message = "The phone could not do it. Check its connection.")
        assertEquals(noAnswer.copy(reason = "The phone could not do it. Check its connection."), p.sos)
    }

    @Test fun rateLimitedSosIsNoAnswer() = phone { p ->
        p.sos()
        p.answer(0, ok = false, message = "Wait a minute and try again.")
        assertEquals(noAnswer.copy(reason = "Wait a minute and try again."), p.sos)
    }

    @Test fun lateYesStillCounts() = phone { p ->
        p.sos()
        advanceTimeBy(timeout)
        assertEquals(noAnswer, p.sos)
        p.answer(0, ok = true)
        assertEquals(sentSos, p.sos)
    }

    /** The phone's cooldown says yes to a retry even when the first SOS failed. */
    @Test fun cooldownYesAfterAFailedSosIsNotSent() = phone { p ->
        p.sos()
        p.answer(0, ok = false, message = "The phone could not do it. Check its connection.")
        p.tracker.dismiss(Slot.Sos)
        p.sos()
        assertEquals(sending, p.sos)
        p.answer(1, ok = true, message = "An SOS was just sent.")
        // The phone did not try again: the wearer is told to wait a minute.
        assertEquals(noAnswer.copy(tooSoon = true), p.sos)
    }

    @Test fun yesToTheFirstTrySettlesTheRetry() = phone { p ->
        p.sos()
        advanceTimeBy(timeout)
        p.tracker.dismiss(Slot.Sos)
        p.sos()
        p.answer(1, ok = true, message = "An SOS was just sent.")
        assertEquals(noAnswer.copy(tooSoon = true), p.sos)
        p.answer(0, ok = true)
        assertEquals(sentSos, p.sos)
    }

    @Test fun cooldownYesRightAfterASentSosIsSent() = phone { p ->
        p.sos()
        p.answer(0, ok = true)
        p.tracker.dismiss(Slot.Sos)
        p.sos()
        assertEquals(sending, p.sos)
        p.answer(1, ok = true, message = "An SOS was just sent.")
        assertEquals(sentSos, p.sos)
    }

    @Test fun retryWithoutPhoneDoesNotClaimNobodyWasTold() = phone { p ->
        p.sos()
        advanceTimeBy(timeout)
        p.tracker.dismiss(Slot.Sos)
        p.phones = 0
        p.sos()
        assertEquals(noAnswer, p.sos)
    }

    @Test fun anOldUnsettledSosIsForgotten() = phone { p ->
        p.sos()
        advanceTimeBy(CommandTracker.RUN_GAP_MS + timeout)
        p.tracker.dismiss(Slot.Sos)
        p.phones = 0
        p.sos()
        assertEquals(CommandStatus.NotSent(Cmd.Sos), p.sos)
    }

    @Test fun olderCommandOfTheSameKindDoesNotOverwriteTheNewer() = phone { p ->
        p.tracker.send(Slot.Reply, Cmd.Reply, "ok")
        p.tracker.send(Slot.Reply, Cmd.Reply, "omw")
        p.answer(0, ok = true)
        assertEquals(CommandStatus.Sending(Cmd.Reply, "omw"), p.tracker.status(Slot.Reply).value)
    }

    @Test fun dismissedResultStaysAway() = phone { p ->
        p.tracker.send(Slot.CheckIn, Cmd.CheckIn)
        p.tracker.dismiss(Slot.CheckIn)
        p.answer(0, ok = true)
        advanceTimeBy(timeout)
        assertEquals(CommandStatus.Idle, p.tracker.status(Slot.CheckIn).value)
    }

    @Test fun reopenedScreenShowsAFreshSosOnly() = phone { p ->
        assertFalse(p.tracker.resume(Slot.Sos))
        p.sos()
        assertTrue(p.tracker.resume(Slot.Sos))
        p.answer(0, ok = true)
        advanceTimeBy(CommandTracker.RESUME_MS)
        assertFalse(p.tracker.resume(Slot.Sos))
        assertEquals(CommandStatus.Idle, p.sos)
    }

    @Test fun retriedCheckInDuringTheCooldownIsNotCalledNotSent() = phone { p ->
        p.checkIn()
        advanceTimeBy(timeout)
        p.tracker.dismiss(Slot.CheckIn)
        p.checkIn()
        p.answer(1, ok = false, message = "Wait a minute and try again.")
        assertEquals(CommandStatus.NoAnswer(Cmd.CheckIn, "Wait a minute and try again."), p.checkIn)
        p.answer(0, ok = true)
        assertEquals(CommandStatus.Sent(Cmd.CheckIn), p.checkIn)
    }

    @Test fun retriedCheckInWithoutPhoneIsNotCalledNotSent() = phone { p ->
        p.checkIn()
        advanceTimeBy(timeout)
        p.tracker.dismiss(Slot.CheckIn)
        p.phones = 0
        p.checkIn()
        assertEquals(CommandStatus.NoAnswer(Cmd.CheckIn), p.checkIn)
    }

    @Test fun aHandOverThatHangsEndsInNoAnswer() = phone { p ->
        p.hangs = true
        p.sos()
        assertEquals(sending, p.sos)
        advanceTimeBy(timeout)
        assertEquals(noAnswer, p.sos)
    }

    @Test fun anotherSosRightAfterASentOneDoesNotSayNobodyWasAlerted() = phone { p ->
        p.sos()
        p.answer(0, ok = true)
        p.tracker.dismiss(Slot.Sos)
        p.phones = 0
        p.sos()
        assertEquals(CommandStatus.NotSent(Cmd.Sos, earlierSent = true), p.sos)
    }

    @Test fun oneOfTwoPhonesRefusingSettlesNothing() = phone { p ->
        p.phones = 2
        p.sos()
        p.answer(0, ok = false, message = "Open Orbitly on your phone first.", cmd = "", from = "old")
        assertEquals(sending, p.sos)
        advanceTimeBy(timeout)
        assertEquals(noAnswer, p.sos)
        p.answer(0, ok = false, message = "Open Orbitly on your phone first.", cmd = "", from = "new")
        assertEquals(CommandStatus.NotSent(Cmd.Sos, "Open Orbitly on your phone first."), p.sos)
        p.answer(0, ok = true, from = "new")
        assertEquals(sentSos, p.sos)
    }

    @Test fun aRefusalNeverReplacesAnOpenAnswer() = phone { p ->
        p.sos()
        p.answer(0, ok = false, message = "The phone could not do it. Check its connection.")
        p.answer(0, ok = false, message = "Open Orbitly on your phone first.", cmd = "")
        assertEquals(noAnswer.copy(reason = "The phone could not do it. Check its connection."), p.sos)
    }

    @Test fun logKeepsAYesAndDropsTheOldest() {
        val log = AnswerLog(keep = 2)
        log.add(CommandResult("a", "sos", true, 0, ""))
        log.add(CommandResult("a", "", false, 0, "Open Orbitly on your phone first."))
        assertTrue(log.answers.value.getValue("a").getValue("").ok)
        log.add(CommandResult("b", "ack", false, 0, ""))
        log.add(CommandResult("c", "ack", false, 0, ""))
        assertEquals(setOf("b", "c"), log.answers.value.keys)
    }
}
