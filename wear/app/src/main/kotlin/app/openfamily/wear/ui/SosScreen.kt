package app.openfamily.wear.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.material.Text
import app.openfamily.wear.R
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.CommandTracker.Slot
import app.openfamily.wear.logic.Commands
import app.openfamily.wear.logic.Sos
import app.openfamily.wear.logic.SosState
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun SosScreen(vm: WearViewModel, goBack: () -> Unit) {
    // Opened again while an SOS is on its way, or just after: show how that one went.
    val resumed = remember { vm.commands.resume(Slot.Sos) }
    var st by remember { mutableStateOf(if (resumed) SosState(SosState.Phase.Sending, SosState.HOLD_MS, 0) else SosState()) }
    var sent by remember { mutableStateOf(resumed) }
    val status by vm.commands.status(Slot.Sos).collectAsState()
    val haptic = LocalHapticFeedback.current
    // The hold timer rewrites [st] every 50 ms. Only phase and seconds are read while composing,
    // so the screen recomposes when one of those changes; the progress ring reads holdMs while drawing.
    val phase by remember { derivedStateOf { st.phase } }
    val secondsLeft by remember { derivedStateOf { st.secondsLeft } }

    LaunchedEffect(phase) {
        when (phase) {
            SosState.Phase.Countdown -> {
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                while (true) {
                    delay(1000)
                    st = Sos.tick(st)
                    if (st.phase != SosState.Phase.Countdown) break
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                }
            }
            SosState.Phase.Sending -> if (!sent) {
                sent = true
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                vm.commands.send(Slot.Sos, Commands.Cmd.Sos)
            }
            else -> {}
        }
    }

    fun reset() {
        st = SosState()
        sent = false
        vm.commands.dismiss(Slot.Sos)
    }
    SosContent(
        phase = phase,
        secondsLeft = secondsLeft,
        status = status,
        progress = { st.holdMs.toFloat() / SosState.HOLD_MS },
        onHold = { dt -> st = Sos.hold(st, dt); st },
        onRelease = { st = Sos.release(st) },
        onCancel = { st = Sos.cancel(st); haptic.performHapticFeedback(HapticFeedbackType.LongPress) },
        onRetry = { reset() },
        onDone = { reset(); goBack() },
    )
}

/**
 * The SOS screen for one step of [Sos]; [progress] (0 to 1) is read only while drawing. [onRetry] goes back to the
 * hold button after an SOS that failed or was not confirmed, [onDone] leaves after one that was sent.
 */
@Composable
fun SosContent(
    phase: SosState.Phase,
    secondsLeft: Int,
    status: CommandStatus,
    progress: () -> Float,
    onHold: (Long) -> SosState,
    onRelease: () -> Unit,
    onCancel: () -> Unit,
    onRetry: () -> Unit,
    onDone: () -> Unit,
) {
    when (phase) {
        SosState.Phase.Sending -> SosResult(status, onRetry, onDone)
        SosState.Phase.Countdown -> WatchPage {
            ScreenTitle("Sending SOS in", Modifier.at(25.dp), style = watchText(12.sp, FontWeight.SemiBold))
            RoundButton("$secondsLeft", if (secondsLeft == 1) "1 second left" else "$secondsLeft seconds left", Modifier.at(49.dp), size = 66.dp, textSize = 42.dp, live = true)
            PillButton("Cancel", Modifier.at(129.dp), style = WatchType.ButtonLarge, onClick = onCancel)
        }
        else -> WatchPage {
            val holding = phase == SosState.Phase.Holding
            // One item in both looks: the finger that is down stays on the same button while it grows.
            HoldButton(holding, progress, onHold, onRelease, Modifier.at(if (holding) 31.dp else 34.dp))
            if (holding) {
                StatusText("Keep holding", Modifier.at(143.dp), style = WatchType.Title, color = WatchColors.Text)
                StatusText("Let go to stop", Modifier.at(160.dp), style = watchText(10.sp))
            } else {
                ScreenTitle("Hold to alert your circle", Modifier.at(102.dp), style = watchText(12.sp, FontWeight.Bold), sidePadding = 20.dp)
                StatusText(withBold("Does ", "not", " call\nemergency services"), Modifier.at(118.dp), style = watchText(11.sp, FontWeight.Medium), color = WatchColors.SosText)
                StatusText("5 seconds to cancel", Modifier.at(148.dp), style = watchText(10.sp))
            }
        }
    }
}

/** On its way, sent, not sent, or not known. [CommandStatus.Sent] is the only way to "SOS sent". */
@Composable
private fun SosResult(status: CommandStatus, onRetry: () -> Unit, onDone: () -> Unit) {
    val notContacted = withBold("Emergency services were\n", "NOT", " contacted")
    when (status) {
        CommandStatus.Idle, is CommandStatus.Sending -> WatchPage {
            SendingSpinner(Modifier.at(29.dp))
            ScreenTitle("Sending...", Modifier.at(75.dp), style = watchText(16.sp, FontWeight.Bold))
            StatusText("Waiting for your phone\nto confirm", Modifier.at(98.dp))
            StatusText(notContacted, Modifier.at(131.dp), color = WatchColors.SosText)
        }
        is CommandStatus.Sent -> WatchPage {
            IconBubble(R.drawable.ic_check, 27.dp, Modifier.at(26.dp), fill = WatchColors.Lime, tint = WatchColors.OnLime)
            ScreenTitle("SOS sent", Modifier.at(55.dp), style = WatchType.Headline, sidePadding = 20.dp)
            StatusText("Your circle was alerted", Modifier.at(77.dp), style = watchText(11.sp, FontWeight.Medium), color = WatchColors.Text)
            StatusText(notContacted, Modifier.at(94.dp), color = WatchColors.SosText)
            PillButton("Done", Modifier.at(129.dp), colors = PillColors.Button, height = 36.dp, onClick = onDone)
        }
        is CommandStatus.NotSent, is CommandStatus.NoAnswer -> WatchPage {
            val unsure = status is CommandStatus.NoAnswer
            IconBubble(
                R.drawable.ic_warning, 23.dp, Modifier.at(25.5.dp), iconSize = 12.dp,
                fill = if (unsure) WatchColors.AmberTint else WatchColors.SosTint, tint = if (unsure) WatchColors.Amber else WatchColors.SosIcon,
            )
            ScreenTitle(
                if (unsure) "No answer" else "SOS not sent", Modifier.at(49.dp), style = watchText(16.sp, FontWeight.Bold),
                color = if (unsure) WatchColors.AmberText else WatchColors.Text, sidePadding = 20.dp,
            )
            StatusText(
                if (unsure) "Your phone did not confirm.\nIt may not have been sent."
                else "${(status as CommandStatus.NotSent).reason ?: "Phone not connected."}\nNobody was alerted.",
                Modifier.at(70.dp), sidePadding = 16.dp,
            )
            StatusText("If it is urgent, call\nemergency services", Modifier.at(99.5.dp), style = watchText(11.sp, FontWeight.Bold), color = WatchColors.SosText)
            PillButton("Try again", Modifier.at(132.dp), colors = PillColors.Sos, height = 35.dp, onClick = onRetry)
        }
    }
}

private fun withBold(before: String, bold: String, after: String) = buildAnnotatedString {
    append(before)
    withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(bold) }
    append(after)
}

/** The round SOS button; while held it grows into a ring that fills up with [progress]. */
@Composable
private fun HoldButton(holding: Boolean, progress: () -> Float, onHold: (Long) -> SosState, onRelease: () -> Unit, modifier: Modifier) {
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val hold by rememberUpdatedState(onHold)
    val release by rememberUpdatedState(onRelease)
    LaunchedEffect(holding) { if (holding) haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove) }
    Box(
        modifier
            .pointerInput(Unit) {
                awaitEachGesture {
                    awaitFirstDown().consume()
                    val job = scope.launch {
                        while (true) {
                            delay(HOLD_STEP_MS)
                            if (hold(HOLD_STEP_MS).phase == SosState.Phase.Countdown) break
                        }
                    }
                    try {
                        // Every move is taken, so a finger that slips a little does not scroll the page or swipe it away.
                        do {
                            val e = awaitPointerEvent()
                            e.changes.forEach { it.consume() }
                        } while (e.changes.any { it.pressed })
                    } finally {
                        job.cancel()
                        release()
                    }
                }
            }
            // Screen readers cannot measure a hold: their long press starts the countdown, which can be cancelled.
            .clearAndSetSemantics {
                contentDescription = if (holding) "SOS button filling up while held" else "Hold to send SOS"
                role = Role.Button
                onLongClick("start the SOS countdown") { hold(SosState.HOLD_MS); true }
            },
    ) {
        if (holding) HoldRing(progress) else RoundButton("SOS", "Hold to send SOS")
    }
}

@Composable
private fun HoldRing(progress: () -> Float) {
    val ambient = LocalAmbient.current
    Box(Modifier.size(106.dp), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            // The board's measures, on a 200 wide drawing.
            val u = size.width / 200f
            val ring = Stroke(10 * u, cap = StrokeCap.Round)
            if (!ambient) drawCircle(WatchColors.Sos)
            drawCircle(WatchColors.SosTrack, radius = 88 * u, style = ring)
            drawArc(
                WatchColors.OnSos, -90f, 360f * progress().coerceIn(0f, 1f), false,
                topLeft = Offset(12 * u, 12 * u), size = Size(176 * u, 176 * u), style = ring,
            )
        }
        Text("SOS", style = watchText(with(LocalDensity.current) { 26.5.dp.toSp() }, FontWeight.Bold, 1f), color = WatchColors.OnSos, maxLines = 1, softWrap = false)
    }
}

private const val HOLD_STEP_MS = 50L
