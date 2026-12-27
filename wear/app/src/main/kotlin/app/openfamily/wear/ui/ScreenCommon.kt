package app.openfamily.wear.ui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openfamily.wear.R
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.CommandTracker
import app.openfamily.wear.logic.Geo

internal fun now() = System.currentTimeMillis()

@Composable
fun isMetric(): Boolean = remember { Geo.usesMetric() }

/** Forgets the result of a command when its screen is left, so the screen starts afresh next time. */
@Composable
internal fun DismissOnLeave(commands: CommandTracker, slot: CommandTracker.Slot) {
    DisposableEffect(slot) { onDispose { commands.dismiss(slot) } }
}

/** An icon and one line, for a screen with nothing to list. */
@Composable
internal fun EmptyPage(title: String?, icon: Int, text: String, iconTop: Dp = 55.dp, textTop: Dp = 110.dp) = WatchPage {
    if (title != null) ScreenTitle(title, Modifier.at(26.dp))
    IconBubble(icon, 44.dp, Modifier.at(iconTop))
    StatusText(text, Modifier.at(textTop), style = WatchType.Empty, color = WatchColors.Text)
}

/** A command is on its way. */
@Composable
internal fun SendingPage() = WatchPage {
    SendingSpinner(Modifier.at(43.dp, shrinkTo = 24.dp))
    ScreenTitle("Sending...", Modifier.at(89.dp), style = watchText(16.sp, FontWeight.Bold))
    StatusText("Waiting for your phone\nto confirm", Modifier.at(112.dp))
}

/** A command that failed, or may have, in the phone's own words if it gave any; nothing is drawn for other states. The SOS screen has its own pages. */
@Composable
internal fun FailedPage(status: CommandStatus, onBack: () -> Unit) {
    val unsure = status is CommandStatus.NoAnswer
    val reason = (status as? CommandStatus.NotSent)?.reason ?: (status as? CommandStatus.NoAnswer)?.reason
    if (!unsure && status !is CommandStatus.NotSent) return
    WatchPage {
        IconBubble(
            if (unsure || reason != null) R.drawable.ic_warning else R.drawable.ic_phone_off, 44.dp, Modifier.at(31.dp, shrinkTo = 30.dp),
            fill = WatchColors.AmberTint, tint = WatchColors.Amber,
        )
        ScreenTitle(if (!unsure) "Not sent" else if (reason != null) "Not confirmed" else "No answer", Modifier.at(82.dp), style = WatchType.Headline, sidePadding = 12.dp)
        StatusText(
            when {
                reason != null -> reason
                unsure -> "Your phone did not\nconfirm."
                else -> "The phone is\nnot connected."
            },
            Modifier.at(104.dp),
        )
        PillButton("Back", Modifier.at(137.dp), colors = PillColors.Button, height = 32.dp, onClick = onBack)
    }
}

/** The ring that turns while a command is on its way; it stands still in ambient mode. */
@Composable
internal fun SendingSpinner(modifier: Modifier = Modifier) {
    val ambient = LocalAmbient.current
    val angle = if (ambient) null else rememberInfiniteTransition(label = "sending")
        .animateFloat(0f, 360f, infiniteRepeatable(tween(1_000, easing = LinearEasing)), label = "angle")
    Canvas(modifier.size(42.dp)) {
        val stroke = Stroke(size.width * 0.09f, cap = StrokeCap.Round)
        val d = size.width * 0.82f
        val at = Offset((size.width - d) / 2, (size.height - d) / 2)
        drawCircle(WatchColors.Bubble, radius = d / 2, style = stroke)
        // Read while drawing: a frame redraws the ring and recomposes nothing.
        drawArc(WatchColors.Text, -90f + (angle?.value ?: 0f), 90f, false, topLeft = at, size = Size(d, d), style = stroke)
    }
}
