package app.openfamily.wear.logic

import app.openfamily.wear.data.Snapshot.CommandResult
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** What the user is told about a command they sent. */
sealed interface CommandStatus {
    data object Idle : CommandStatus
    /** On its way, or waiting for the phone's answer. [arg] is the command's argument (alert id, minutes, reply id). */
    data class Sending(val cmd: Commands.Cmd, val arg: String? = null) : CommandStatus
    /** The phone said yes to this very command. */
    data class Sent(val cmd: Commands.Cmd, val arg: String? = null) : CommandStatus
    /** It certainly did not happen. [reason]: the phone's words, null when the phone was not connected. */
    data class NotSent(val cmd: Commands.Cmd, val reason: String? = null) : CommandStatus
    /** Nobody knows: no answer in time, or one that settles nothing. It may or may not have happened. */
    data class NoAnswer(val cmd: Commands.Cmd) : CommandStatus
}

/** The phone's answers of late, by command id. Safe from any thread. */
class AnswerLog(private val keep: Int = 20) {
    private val _answers = MutableStateFlow<Map<String, CommandResult>>(emptyMap())
    val answers: StateFlow<Map<String, CommandResult>> = _answers.asStateFlow()

    @Synchronized
    fun add(r: CommandResult) {
        val old = _answers.value[r.id]
        // Every snapshot repeats the last answer. With two phones paired, one's refusal must not hide the other's yes.
        if (old == r || old?.ok == true) return
        val next = LinkedHashMap(_answers.value)
        next.remove(r.id)
        next[r.id] = r
        while (next.size > keep) next.remove(next.keys.first())
        _answers.value = next
    }

    @Synchronized
    fun clear() {
        _answers.value = emptyMap()
    }
}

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

    fun verdict(a: Attempt, answers: Map<String, CommandResult>): Verdict {
        val r = answers[a.id] ?: return Verdict.None
        // The direct refusal carries no command name.
        if (r.cmd.isNotEmpty() && r.cmd != a.cmd.wire) return Verdict.None
        return when {
            // A real yes to an SOS has no message. "An SOS was just sent." is about an earlier one, and the phone
            // says it even when that earlier one failed.
            r.ok -> if (a.cmd == Commands.Cmd.Sos && r.message.isNotEmpty()) Verdict.Repeat else Verdict.Yes
            // The server's rate limit: for an SOS that can mean that one went out moments ago, from the phone itself.
            a.cmd == Commands.Cmd.Sos && r.message.startsWith("Wait a minute") -> Verdict.Unclear
            REFUSALS.any { r.message.startsWith(it) } -> Verdict.No
            else -> Verdict.Unclear
        }
    }

    /**
     * Status of [run]: the attempts, oldest first, at getting one thing done (an SOS and its retries; one attempt for
     * everything else). [previousSent]: the SOS just before this run was sent.
     */
    fun status(run: List<Attempt>, answers: Map<String, CommandResult>, previousSent: Boolean = false): CommandStatus {
        val last = run.lastOrNull() ?: return CommandStatus.Idle
        val verdicts = run.map { verdict(it, answers) }
        val firstDelivered = run.zip(verdicts).firstOrNull { (a, _) -> a.handover != Handover.NotReachable }?.second
        if (Verdict.Yes in verdicts || previousSent && firstDelivered == Verdict.Repeat) return CommandStatus.Sent(last.cmd, last.arg)
        if (verdicts.last() == Verdict.None && last.handover != Handover.NotReachable && !last.timedOut) return CommandStatus.Sending(last.cmd, last.arg)
        // "Not sent" is a promise that nobody was told: every attempt must have failed for certain.
        val allFailed = run.zip(verdicts).all { (a, v) -> v == Verdict.No || v == Verdict.None && a.handover == Handover.NotReachable }
        if (!allFailed) return CommandStatus.NoAnswer(last.cmd)
        return CommandStatus.NotSent(last.cmd, if (verdicts.last() == Verdict.No) answers[last.id]?.message?.ifEmpty { null } else null)
    }
}

/**
 * Sends commands and follows each one until the phone answers. Every kind of command has its own status, and only
 * an answer with the command's own id changes it, so an answer to one can never show as the result of another.
 * An answer that comes after the timeout still counts. Call it from one thread ([scope]'s).
 */
class CommandTracker(
    private val scope: CoroutineScope,
    private val answers: StateFlow<Map<String, CommandResult>>,
    private val clock: () -> Long = System::currentTimeMillis,
    /** False only when it is certain that nothing left the watch. */
    private val handOver: suspend (Commands.Built) -> Boolean,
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
        val retry = slot == Slot.Sos && last != null && now - last.atMs < RUN_GAP_MS && outcome(e) !is CommandStatus.Sent
        if (!retry) {
            e.previousSentAt = last?.atMs?.takeIf { outcome(e) is CommandStatus.Sent }
            e.run = emptyList()
        }
        e.run += CommandOutcome.Attempt(built.id, cmd, arg, now)
        e.shown = true
        publish(e)
        e.follow?.cancel()
        e.follow = scope.launch { answers.collect { publish(e) } }
        // Not cancelled by a later command or by leaving the screen: what was asked for still goes out.
        scope.launch {
            val handed = handOver(built)
            update(e, built.id) { it.copy(handover = if (handed) CommandOutcome.Handover.Handed else CommandOutcome.Handover.NotReachable) }
            if (!handed) return@launch
            delay(ANSWER_TIMEOUT_MS)
            update(e, built.id) { it.copy(timedOut = true) }
        }
    }

    /** The user has seen the result. An SOS keeps its attempts, so that a retry knows about them. */
    fun dismiss(slot: Slot) {
        val e = entries.getValue(slot)
        e.shown = false
        e.follow?.cancel()
        e.follow = null
        e.status.value = CommandStatus.Idle
    }

    /** Whether a command of this kind is still worth showing when its screen is opened again; drops an old one. */
    fun resume(slot: Slot): Boolean {
        val e = entries.getValue(slot)
        val at = e.run.lastOrNull()?.atMs
        if (e.shown && at != null && clock() - at < RESUME_MS) return true
        dismiss(slot)
        return false
    }

    private fun outcome(e: Entry): CommandStatus {
        val first = e.run.firstOrNull()?.atMs ?: 0
        return CommandOutcome.status(e.run, answers.value, e.previousSentAt?.let { first - it < REPEAT_MS } ?: false)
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
        /** SOS attempts closer together than this are one emergency. */
        const val RUN_GAP_MS = 10 * 60_000L
        /** The phone's SOS cooldown is 60 s after it ran the first one, which can be a while after it was sent. */
        const val REPEAT_MS = 2 * 60_000L
        const val RESUME_MS = 2 * 60_000L
    }
}
