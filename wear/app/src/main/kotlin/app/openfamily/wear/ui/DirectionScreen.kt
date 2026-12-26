package app.openfamily.wear.ui

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import app.openfamily.wear.R
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.CompassTuning
import app.openfamily.wear.logic.Geo
import app.openfamily.wear.logic.Presenter
import kotlinx.coroutines.delay

@Composable
fun CompassScreen(vm: WearViewModel, id: String) {
    val s by vm.snapshot.collectAsState()
    val here by vm.here.collectAsState()
    val m = s?.members?.firstOrNull { it.id == id }
    val ambient = LocalAmbient.current
    val h = here
    val bearing = if (m != null && m.hasPosition && h != null) Geo.bearingDeg(h.lat, h.lon, m.lat!!, m.lon!!) else null
    val compass = rememberCompass(enabled = !ambient, bearingDeg = bearing, here = h)

    // While this screen is open and awake the phone is asked for a position every 2 s (the same `finding` request
    // the Apple Watch makes); ambient mode, the screen turning off and leaving this screen all end it.
    val lifecycleOwner = LocalLifecycleOwner.current
    LifecycleResumeEffect(ambient, bearing != null) {
        val on = !ambient && bearing != null
        if (on) vm.setFinding(true)
        onPauseOrDispose {
            // Tell the phone right away only if the app stays on screen; on pause the activity sends `hidden`.
            vm.setFinding(false, announce = lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))
        }
    }
    // The cached fix is re-read now and then so distance and bearing follow the wearer; no GPS is started.
    LaunchedEffect(ambient) {
        if (ambient) return@LaunchedEffect
        lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                delay(CompassTuning.HERE_REFRESH_MS)
                vm.refreshHere()
            }
        }
    }

    DirectionContent(m, h, bearing, compass)
}

@Composable
fun DirectionContent(m: Snapshot.Member?, h: Presenter.Here?, bearing: Double?, compass: CompassState) = WatchPage {
    if (m != null) ScreenTitle(m.name, Modifier.at(26.dp))
    if (m == null || !m.hasPosition) {
        IconBubble(R.drawable.ic_pin, 38.dp, Modifier.at(47.dp, shrinkTo = 28.dp))
        StatusText("No location yet", Modifier.at(92.dp), style = WatchType.Title, color = WatchColors.Text)
        StatusText("There is no position\nfor this person yet.", Modifier.at(111.dp))
    } else if (h == null || bearing == null) {
        IconBubble(R.drawable.ic_pin, 38.dp, Modifier.at(47.dp, shrinkTo = 28.dp), fill = WatchColors.AmberTint, tint = WatchColors.Amber)
        StatusText("Allow location", Modifier.at(92.dp), style = WatchType.Title, color = WatchColors.Text)
        StatusText("Orbitly needs it on this\nwatch to show distance\nand direction.", Modifier.at(111.dp))
    } else {
        val distance = Geo.formatDistance(Geo.distanceM(h.lat, h.lon, m.lat!!, m.lon!!), isMetric())
        val word = Geo.compassWord(bearing) + when {
            !compass.hasSensor -> ", no compass"
            compass.approxNorth -> ", approx. north"
            else -> " of you"
        }
        // The dial makes room for the hint. It stays the same item, so its state survives the switch.
        val poor = compass.needsCalibration
        Dial(compass, if (poor) 58.dp else 80.dp, if (poor) "Faint arrow, the compass needs calibrating" else "Arrow towards ${m.name}", Modifier.at(46.dp, shrinkTo = 48.dp))
        if (poor) {
            StatusText(distance, Modifier.at(107.dp), style = watchText(16.sp, FontWeight.Bold), color = WatchColors.Text)
            StatusText("Move your wrist in\na figure 8", Modifier.at(129.dp), style = watchText(11.sp, FontWeight.SemiBold), color = WatchColors.AmberText)
            StatusText(word, Modifier.at(158.dp), style = watchText(10.sp), sidePadding = 30.dp)
        } else {
            StatusText(distance, Modifier.at(130.dp), style = watchText(20.sp, FontWeight.Bold), color = WatchColors.Text)
            StatusText(word, Modifier.at(156.dp), style = watchText(11.sp, FontWeight.Medium), sidePadding = 30.dp)
        }
    }
}

/** The direction dial: an arrow to the person and a tick for north. Measures are the board's, on a 200 wide drawing. */
@Composable
private fun Dial(compass: CompassState, size: Dp, description: String, modifier: Modifier) {
    val ambient = LocalAmbient.current
    // Dimmed while the compass needs calibrating: better a faint arrow than a confident wrong one. Read while
    // composing, but it changes only when the hint appears or goes.
    val arrow = (if (ambient) WatchColors.Text else WatchColors.Lime).copy(alpha = if (compass.needsCalibration) 0.4f else 1f)
    val ring = if (ambient) WatchColors.TextMuted else WatchColors.Lime.copy(alpha = 0.5f)
    val hasNorth = compass.hasReading
    Spacer(
        modifier.size(size).semantics { contentDescription = description; role = Role.Image }.drawWithCache {
            val u = this.size.width / 200f
            val c = Offset(100 * u, 100 * u)
            val head = Path().apply {
                moveTo(100 * u, 36 * u)
                lineTo(146 * u, 150 * u)
                lineTo(100 * u, 126 * u)
                lineTo(54 * u, 150 * u)
                close()
            }
            onDrawBehind {
                if (!ambient) drawCircle(WatchColors.Dial, radius = 92 * u, center = c)
                drawCircle(ring, radius = 92 * u, center = c, style = Stroke(6 * u))
                // The two angles are read here, in the draw step: a new frame redraws this and recomposes nothing.
                if (hasNorth) rotate(compass.northDeg.floatValue, c) {
                    drawLine(WatchColors.Text, Offset(c.x, 4 * u), Offset(c.x, 20 * u), strokeWidth = 6 * u, cap = StrokeCap.Round)
                }
                rotate(compass.arrowDeg.floatValue, c) { drawPath(head, arrow) }
            }
        },
    )
}
