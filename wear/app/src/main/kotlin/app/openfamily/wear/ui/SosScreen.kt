package app.openfamily.wear.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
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
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material.Button
import androidx.wear.compose.material.ButtonDefaults
import androidx.wear.compose.material.CompactChip
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import app.openfamily.wear.CommandStatus
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.logic.Commands
import app.openfamily.wear.logic.Sos
import app.openfamily.wear.logic.SosState
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun SosScreen(vm: WearViewModel) {
    var st by remember { mutableStateOf(SosState()) }
    val status by vm.status.collectAsState()
    val haptic = LocalHapticFeedback.current
    var sent by remember { mutableStateOf(false) }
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
                vm.send(Commands.Cmd.Sos)
            }
            else -> {}
        }
    }

    SosContent(
        phase = phase,
        secondsLeft = secondsLeft,
        status = status,
        progress = { st.holdMs.toFloat() / SosState.HOLD_MS },
        onHold = { dt -> st = Sos.hold(st, dt); st },
        onRelease = { st = Sos.release(st) },
        onCancel = { st = Sos.cancel(st); haptic.performHapticFeedback(HapticFeedbackType.LongPress) },
        onDone = { st = SosState(); sent = false; vm.dismissStatus() },
    )
}

/** The SOS screen for one step of [Sos]; [progress] (0 to 1) is read only while drawing. */
@Composable
fun SosContent(
    phase: SosState.Phase,
    secondsLeft: Int,
    status: CommandStatus,
    progress: () -> Float,
    onHold: (Long) -> SosState,
    onRelease: () -> Unit,
    onCancel: () -> Unit,
    onDone: () -> Unit,
) {
    ScreenList {
        when {
            phase == SosState.Phase.Sending -> {
                item { StatusBlock(status, "SOS sent to your circle", "Call emergency services if it is urgent.") }
                item { Text("Emergency services were NOT contacted.", style = MaterialTheme.typography.caption1, textAlign = TextAlign.Center) }
                item { CompactChip(onClick = onDone, label = { Text("Done") }) }
            }
            phase == SosState.Phase.Countdown -> {
                item { Text("Sending SOS in", textAlign = TextAlign.Center) }
                item { Text("$secondsLeft", style = MaterialTheme.typography.display1, color = Brand.Sos) }
                item { Button(onClick = onCancel, colors = ButtonDefaults.secondaryButtonColors()) { Text("Cancel") } }
            }
            else -> {
                item {
                    HoldButton(holding = phase == SosState.Phase.Holding, progress = progress, onHold = onHold, onRelease = onRelease)
                }
                item { Text("Press and hold, then you have 5 seconds to cancel.", style = MaterialTheme.typography.caption1, textAlign = TextAlign.Center) }
                item { Text("Tells your family. Emergency services are NOT called.", style = MaterialTheme.typography.caption1, textAlign = TextAlign.Center, color = MaterialTheme.colors.onSurfaceVariant) }
            }
        }
    }
}

@Composable
private fun HoldButton(holding: Boolean, progress: () -> Float, onHold: (Long) -> SosState, onRelease: () -> Unit) {
    val haptic = LocalHapticFeedback.current
    Box(
        modifier = Modifier
            .size(84.dp)
            .pointerInput(Unit) {
                detectTapGestures(onPress = {
                    coroutineScope {
                        val job = launch {
                            while (true) {
                                delay(50)
                                if (onHold(50).phase == SosState.Phase.Countdown) break
                            }
                        }
                        tryAwaitRelease()
                        job.cancel()
                        onRelease()
                    }
                })
            },
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.fillMaxSize()) {
            drawCircle(Brand.Sos)
            drawArc(
                Color.White, -90f, 360f * progress().coerceIn(0f, 1f), false,
                topLeft = Offset(6.dp.toPx(), 6.dp.toPx()), size = Size(size.width - 12.dp.toPx(), size.height - 12.dp.toPx()),
                style = Stroke(5.dp.toPx(), cap = StrokeCap.Round),
            )
        }
        Text("SOS", color = Color.White, style = MaterialTheme.typography.title2)
    }
    LaunchedEffect(holding) { if (holding) haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove) }
}
