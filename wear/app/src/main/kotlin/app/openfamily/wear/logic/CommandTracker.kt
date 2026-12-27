package app.openfamily.wear.logic

import app.openfamily.wear.data.Snapshot.CommandResult
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** What the user is told about a command they sent. */
sealed interface CommandStatus {
    data object Idle : CommandStatus
    /** On its way, or waiting for the phone's answer. [arg] is the command's argument (alert id, minutes, reply id). */
    data class Sending(val cmd: Commands.Cmd, val arg: String? = null) : CommandStatus
    /** The phone said yes to this very command. */
    data class Sent(val cmd: Commands.Cmd, val arg: String? = null) : CommandStatus
    /**
     * It certainly did not happen. [reason]: the phone's words, null when the phone was not connected.
     * [earlierSent]: another one, a few minutes before, was sent.
     */
    data class NotSent(val cmd: Commands.Cmd, val reason: String? = null, val earlierSent: Boolean = false) : CommandStatus
    /**
     * Nobody knows: no answer in time, or one that settles nothing. It may or may not have happened. [reason]: what
     * the phone said, if it said anything. [tooSoon]: the phone did not even try, it wants a minute between two SOS.
     */
    data class NoAnswer(val cmd: Commands.Cmd, val reason: String? = null, val tooSoon: Boolean = false) : CommandStatus
}

/** The phone's answers of late, by command id and then by the phone that gave them. Safe from any thread. */
class AnswerLog(private val keep: Int = 20) {
    private val _answers = MutableStateFlow<Answers>(emptyMap())
    val answers: StateFlow<Answers> = _answers.asStateFlow()

    /** [source] is the phone's node id: with two phones paired, one's refusal says nothing about the other. */
    @Synchronized
    fun add(r: CommandResult, source: String = "") {
        val old = _answers.value[r.id].orEmpty()
        val before = old[source]
        // Every snapshot repeats the last answer. A yes stays, and a refusal never replaces an answer that left it open.
        if (before == r || before?.ok == true) return
        if (before != null && !r.ok && !CommandOutcome.isRefusal(before) && CommandOutcome.isRefusal(r)) return
        val next = LinkedHashMap(_answers.value)
        next.remove(r.id)
        next[r.id] = old + (source to r)
        while (next.size > keep) next.remove(next.keys.first())
        _answers.value = next
    }

    @Synchronized
    fun clear() {
        _answers.value = emptyMap()
    }
}

typealias Answers = Map<String, Map<String, CommandResult>>

/** Works out what became of a command. Pure functions, unit tested. */
object CommandOutcome {
    enum class Handover { Pending, Handed, NotReachable }

    data class Attempt(
        val id: String,
        val cmd: Commands.Cmd,
        val arg: String? = null,
        val atMs: Long = 0,
        val handover: Handover = Handover.Pending,
        val timedOut: Boolean = false,
        /** How many phones may have it. */
        val phones: Int = 1,
    )

    enum class Verdict {
        /** No answer to this command yet. */
        None,
        Yes,
        /** The phone ran nothing for this SOS: it says one was sent just before (its 60 s cooldown). */
        Repeat,
        /** Refused before anything was done. */
        No,
        /** It went wrong on the way (for example a timeout after the request left the phone). */
        Unclear,
    }

    /**
     * The refusals of the phone app (watch_bridge.dart, WatchListenerService.kt) that come before it does anything.
     * Its other failure text, "The phone could not do it. ...", also covers a request that timed out and may
     * have reached the server, so it does not prove that nothing was sent.
     */
    private val REFUSALS = listOf("Open Orbitly", "The watch clock", "Wait a minute", "Too fast")

    fun isRefusal(r: CommandResult): Boolean = !r.ok && REFUSALS.any { r.message.startsWith(it) }

    /** The answers to [a]. The direct refusal carries no command name. */
    private fun answersTo(a: Attempt, answers: Answers): Collection<CommandResult> =
        answers[a.id].orEmpty().values.filter { it.cmd.isEmpty() || it.cmd == a.cmd.wire }

    fun verdict(a: Attempt, answers: Answers): Verdict {
        val each = answersTo(a, answers).map { verdict(a, it) }
        return when {
            Verdict.Yes in each -> Verdict.Yes
            Verdict.Repeat in each -> Verdict.Repeat
            Verdict.Unclear in each -> Verdict.Unclear
            // One phone's refusal settles nothing while another may still be doing it.
            each.isNotEmpty() && each.size >= a.phones && a.handover != Handover.Pending -> Verdict.No
            else -> Verdict.None
        }
    }

    private fun verdict(a: Attempt, r: CommandResult): Verdict = when {
        // A real yes to an SOS has no message. "An SOS was just sent." is about an earlier one, and the phone
        // says it even when that earlier one failed.
        r.ok -> if (a.cmd == Commands.Cmd.Sos && r.message.isNotEmpty()) Verdict.Repeat else Verdict.Yes
        // The server's rate limit: it can mean that one went out moments ago, from here or from the phone itself.
        (a.cmd == Commands.Cmd.Sos || a.cmd == Commands.Cmd.CheckIn) && r.message.startsWith("Wait a minute") -> Verdict.Unclear
        isRefusal(r) -> Verdict.No
        else -> Verdict.Unclear
    }

    /**
     * Status of [run]: the attempts, oldest first, at getting one thing done (an SOS or an "I'm OK" and its retries; one
     * attempt for everything else). [previousSent]: the SOS just before this run was sent, so recently that the phone's
     * "just sent" is about it. [earlierSent]: one was sent in the last minutes.
     */
    fun status(run: List<Attempt>, answers: Answers, previousSent: Boolean = false, earlierSent: Boolean = false): CommandStatus {
        val last = run.lastOrNull() ?: return CommandStatus.Idle
        val verdicts = run.map { verdict(it, answers) }
        val firstDelivered = run.zip(verdicts).firstOrNull { (a, _) -> a.handover != Handover.NotReachable }?.second
        if (Verdict.Yes in verdicts || previousSent && firstDelivered == Verdict.Repeat) return CommandStatus.Sent(last.cmd, last.arg)
        if (verdicts.last() == Verdict.None && last.handover != Handover.NotReachable && !last.timedOut) return CommandStatus.Sending(last.cmd, last.arg)
        val words = answersTo(last, answers).lastOrNull { verdict(last, it) == verdicts.last() }?.message?.ifEmpty { null }
        // "Not sent" is a promise that nobody was told: every attempt must have failed for certain.
        val allFailed = run.zip(verdicts).all { (a, v) -> v == Verdict.No || v == Verdict.None && a.handover == Handover.NotReachable }
        if (!allFailed) return CommandStatus.NoAnswer(last.cmd, words.takeIf { verdicts.last() == Verdict.Unclear }, tooSoon = verdicts.last() == Verdict.Repeat)
        return CommandStatus.NotSent(last.cmd, words.takeIf { verdicts.last() == Verdict.No }, earlierSent)
    }
}

/**
 * Sends commands and follows each one until the phone answers. Every kind of command has its own status, and only
 * an answer with the command's own id changes it, so an answer to one can never show as the result of another.
 * An answer that comes after the timeout still counts. Call it from one thread ([scope]'s).
 */
class CommandTracker(
    private val scope: CoroutineScope,
    private val answers: StateFlow<Answers>,
    private val clock: () -> Long = System::currentTimeMillis,
    /** How many phones may have it now; 0 only when it is certain that nothing left the watch. */
    private val handOver: suspend (Commands.Built) -> Int,
) {
    enum class Slot { Sos, CheckIn, Sharing, Reply, Ack }

    private class Entry {
        val status = MutableStateFlow<CommandStatus>(CommandStatus.Idle)
        var run: List<CommandOutcome.Attempt> = emptyList()
        var previousSentAt: Long? = null
        var shown = false
        var follow: Job? = null
    }

    private val entries = Slot.entries.associateWith { Entry() }

    fun status(slot: Slot): StateFlow<CommandStatus> = entries.getValue(slot).status

    fun send(slot: Slot, cmd: Commands.Cmd, arg: String? = null) {
        val e = entries.getValue(slot)
        val now = clock()
        val built = Commands.build(cmd, arg, nowMs = now)
        val last = e.run.lastOrNull()
        val retry = slot in RETRIED && last != null && now - last.atMs < RUN_GAP_MS && outcome(e) !is CommandStatus.Sent
        if (!retry) {
            e.previousSentAt = last?.atMs?.takeIf { outcome(e) is CommandStatus.Sent }
            e.run = emptyList()
        }
        e.run += CommandOutcome.Attempt(built.id, cmd, arg, now)
        e.shown = true
        publish(e)
        e.follow?.cancel()
        e.follow = scope.launch { answers.collect { publish(e) } }
        // Neither is cancelled by a later command or by leaving the screen: what was asked for still goes out. The
        // time limit runs from here, so a hand-over that hangs ends in "No answer" too.
        scope.launch {
            val phones = handOver(built)
            update(e, built.id) {
                if (phones > 0) it.copy(handover = CommandOutcome.Handover.Handed, phones = phones) else it.copy(handover = CommandOutcome.Handover.NotReachable)
            }
        }
        scope.launch {
            delay(ANSWER_TIMEOUT_MS)
            update(e, built.id) { it.copy(timedOut = true) }
        }
    }

    /** Shows [status] again: a result from an earlier process that was never answered. Its attempts ended with it. */
    fun restore(slot: Slot, status: CommandStatus) {
        val e = entries.getValue(slot)
        e.shown = true
        e.status.value = status
    }

    /** The user has seen the result. An SOS and an "I'm OK" keep their attempts, so that a retry knows about them. */
    fun dismiss(slot: Slot) {
        val e = entries.getValue(slot)
        e.shown = false
        e.follow?.cancel()
        e.follow = null
        e.status.value = CommandStatus.Idle
    }

    /**
     * Drops a "sent" that is too old to show without saying how old it is. A failure stays until it is dismissed: the
     * user may believe that it went out. True when there is something to show.
     */
    fun resume(slot: Slot): Boolean {
        val e = entries.getValue(slot)
        val at = e.run.lastOrNull()?.atMs
        if (e.shown && (e.status.value !is CommandStatus.Sent || at != null && clock() - at < RESUME_MS)) return true
        dismiss(slot)
        return false
    }

    /**
     * Waits, after the result was dismissed for another try, for the phone's late yes to the tries so far, and shows it.
     * False when none came while a new try would still belong to them, or when they were already confirmed: that yes is
     * about an earlier command, not a late one.
     */
    suspend fun awaitLateYes(slot: Slot): Boolean {
        val e = entries.getValue(slot)
        val last = e.run.lastOrNull() ?: return false
        if (outcome(e) is CommandStatus.Sent) return false
        withTimeoutOrNull((last.atMs + RUN_GAP_MS - clock()).coerceAtLeast(0)) { answers.first { outcome(e) is CommandStatus.Sent } } ?: return false
        if (e.run.lastOrNull()?.id != last.id) return false
        e.shown = true
        publish(e)
        return true
    }

    private fun outcome(e: Entry): CommandStatus {
        val first = e.run.firstOrNull()?.atMs ?: 0
        val sinceSent = e.previousSentAt?.let { first - it } ?: Long.MAX_VALUE
        return CommandOutcome.status(e.run, answers.value, previousSent = sinceSent < REPEAT_MS, earlierSent = sinceSent < RUN_GAP_MS)
    }

    private fun publish(e: Entry) {
        if (e.shown) e.status.value = outcome(e)
    }

    private fun update(e: Entry, id: String, change: (CommandOutcome.Attempt) -> CommandOutcome.Attempt) {
        e.run = e.run.map { if (it.id == id) change(it) else it }
        publish(e)
    }

    companion object {
        const val ANSWER_TIMEOUT_MS = 20_000L
        /** The kinds whose retry belongs to the tries before it. */
        private val RETRIED = setOf(Slot.Sos, Slot.CheckIn)
        /** Attempts closer together than this are one emergency (or one "I'm OK"). */
        const val RUN_GAP_MS = 10 * 60_000L
        /** The phone's SOS cooldown is 60 s after it ran the first one, which can be a while after it was sent. */
        const val REPEAT_MS = 2 * 60_000L
        const val RESUME_MS = 2 * 60_000L
    }
}
