package app.openfamily.wear.logic

import app.openfamily.wear.logic.CommandTracker.Slot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** Keeps an SOS that is not settled beyond the end of the process, which the system can end at any time. */
interface SosMemory {
    /** What was left open: [CommandStatus.NotSent] or [CommandStatus.NoAnswer]; null when nothing was. */
    fun read(): CommandStatus?

    /** null: nothing is open. */
    fun write(open: CommandStatus?)

    object None : SosMemory {
        override fun read(): CommandStatus? = null
        override fun write(open: CommandStatus?) = Unit
    }
}

/**
 * The SOS from the hold to the phone's answer. It lives in the process, not in a screen, because a screen that is
 * stopped or drawn anew must neither hold an SOS back nor lose it:
 *
 * - The countdown goes on, and the SOS is sent on time, when the app leaves the screen (wrist down, crown pressed).
 *   Only Cancel, or going back to another screen of the app ([leave]), stops it.
 * - An SOS is never sent late. If the watch slept through the countdown, nothing is sent and the screen says so
 *   ([SosState.Phase.Interrupted]).
 * - An SOS that did not go out, or may not have, is never forgotten silently: [alarm] is called, and the result stays
 *   until the wearer has answered it, also in a later process ([memory]).
 *
 * Call it from one thread ([scope]'s).
 */
class SosFlow(
    private val scope: CoroutineScope,
    private val commands: CommandTracker,
    /** Milliseconds that also count while the watch sleeps and never jump (SystemClock.elapsedRealtime). */
    private val clock: () -> Long,
    /** Keeps the processor awake (true) from the start of the countdown until the phone's answer or the time limit. */
    private val stayAwake: (Boolean) -> Unit = {},
    /** The SOS ended in anything but "sent"; the wearer may not be looking. */
    private val alarm: () -> Unit = {},
    private val memory: SosMemory = SosMemory.None,
) {
    private val _state = MutableStateFlow(SosState())
    val state: StateFlow<SosState> = _state.asStateFlow()

    /** A countdown is running, or an SOS is on its way or failed: the app has to open on the SOS screen. */
    val unsettled: Boolean
        get() = when (_state.value.phase) {
            SosState.Phase.Countdown, SosState.Phase.Interrupted -> true
            SosState.Phase.Sending -> commands.status(Slot.Sos).value !is CommandStatus.Sent
            else -> false
        }

    private var countdown: Job? = null
    private var lateYes: Job? = null

    init {
        memory.read()?.let {
            commands.restore(Slot.Sos, it)
            _state.value = SosState(SosState.Phase.Sending, SosState.HOLD_MS, 0)
        }
        // Written as it changes, so that a late yes also closes it. On its way counts as not known.
        scope.launch {
            commands.status(Slot.Sos).collect {
                when (it) {
                    is CommandStatus.Sending -> memory.write(CommandStatus.NoAnswer(Commands.Cmd.Sos))
                    is CommandStatus.NotSent, is CommandStatus.NoAnswer -> memory.write(it)
                    is CommandStatus.Sent -> memory.write(null)
                    CommandStatus.Idle -> Unit
                }
            }
        }
    }

    /** The finger is down for another [dtMs]; returns the new state. */
    fun hold(dtMs: Long): SosState {
        val before = _state.value.phase
        _state.value = Sos.hold(_state.value, dtMs)
        if (_state.value.phase == SosState.Phase.Countdown && before != SosState.Phase.Countdown) startCountdown()
        return _state.value
    }

    fun release() {
        _state.value = Sos.release(_state.value)
    }

    fun cancel() {
        if (_state.value.phase == SosState.Phase.Sending) return
        stopCountdown()
        _state.value = SosState()
    }

    private fun startCountdown() {
        stayAwake(true)
        // A process that ends during the countdown sends nothing: the next one has to say so.
        memory.write(CommandStatus.NotSent(Commands.Cmd.Sos, CUT_OFF))
        val start = clock()
        countdown = scope.launch {
            var tick = 1
            while (true) {
                val due = start + tick++ * 1000L
                delay((due - clock()).coerceAtLeast(0))
                if (clock() - due > MAX_LATE_MS) {
                    _state.value = SosState(SosState.Phase.Interrupted)
                    alarm()
                    stayAwake(false)
                    return@launch
                }
                val next = Sos.tick(_state.value)
                if (!Sos.shouldSend(next)) {
                    _state.value = next
                    continue
                }
                lateYes?.cancel()
                commands.send(Slot.Sos, Commands.Cmd.Sos)
                _state.value = next
                val result = commands.status(Slot.Sos).first { it !is CommandStatus.Sending }
                if (result is CommandStatus.NotSent || result is CommandStatus.NoAnswer) alarm()
                stayAwake(false)
                return@launch
            }
        }
    }

    private fun stopCountdown() {
        if (_state.value.phase != SosState.Phase.Countdown) return
        countdown?.cancel()
        memory.write(null)
        stayAwake(false)
    }

    /** Back to the hold button after an SOS that failed or was not confirmed. If its yes still comes, that is shown. */
    fun retry() {
        done()
        lateYes?.cancel()
        lateYes = scope.launch {
            if (!commands.awaitLateYes(Slot.Sos)) return@launch
            stopCountdown()
            _state.value = SosState(SosState.Phase.Sending, SosState.HOLD_MS, 0)
        }
    }

    /** The result was read. */
    fun done() {
        commands.dismiss(Slot.Sos)
        memory.write(null)
        _state.value = SosState()
    }

    /** The SOS screen comes to the front: show how the last SOS went if it failed or was just now, otherwise the button. */
    fun opened() {
        if (_state.value.phase == SosState.Phase.Sending && !commands.resume(Slot.Sos)) _state.value = SosState()
    }

    /** The wearer went back from the SOS screen. What was sent stays sent, and a countdown that was cut off is still told. */
    fun leave() {
        if (_state.value.phase != SosState.Phase.Sending && _state.value.phase != SosState.Phase.Interrupted) cancel()
    }

    companion object {
        /** A tick that comes later than this means that the watch slept. */
        const val MAX_LATE_MS = 3_000L
        const val CUT_OFF = "The countdown was cut off."
    }
}
