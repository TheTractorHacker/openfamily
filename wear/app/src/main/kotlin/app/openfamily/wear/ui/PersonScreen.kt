package app.openfamily.wear.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.MutableFloatState
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.wear.remote.interactions.RemoteActivityHelper
import app.openfamily.wear.R
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.Format
import app.openfamily.wear.logic.Geo
import app.openfamily.wear.logic.Presenter
import java.util.concurrent.Executors

private val remoteExecutor by lazy { Executors.newSingleThreadExecutor() }

@Composable
fun PersonScreen(vm: WearViewModel, id: String, openCompass: () -> Unit) {
    val s by vm.snapshot.collectAsState()
    val here by vm.here.collectAsState()
    val ctx = LocalContext.current
    PersonContent(s, id, here, openCompass, openOnPhone = { openOnPhone(ctx, it) })
}

/** The watch has no map: asks the paired phone to show the place in its map app, and says so when that fails. */
internal fun openOnPhone(ctx: Context, m: Snapshot.Member) {
    val geo = Uri.parse("geo:${m.lat},${m.lon}?q=${m.lat},${m.lon}(${Uri.encode(m.name)})")
    val intent = Intent(Intent.ACTION_VIEW).addCategory(Intent.CATEGORY_BROWSABLE).setData(geo)
    val opened = RemoteActivityHelper(ctx, remoteExecutor).startRemoteActivity(intent, null)
    opened.addListener({
        if (runCatching { opened.get() }.isFailure) Toast.makeText(ctx, "Could not open it on the phone", Toast.LENGTH_SHORT).show()
    }, ContextCompat.getMainExecutor(ctx))
}

/**
 * A person: who and where at rest. Scrolling down to "Open on phone" replaces that by a short title under the clock,
 * and the direction button then says what it does.
 */
@Composable
fun PersonContent(
    s: Snapshot?, id: String, here: Presenter.Here?, openCompass: () -> Unit, openOnPhone: (Snapshot.Member) -> Unit,
    scroll: ScrollState = rememberScrollState(),
) {
    val m = s?.members?.firstOrNull { it.id == id }
        ?: return EmptyPage(null, R.drawable.ic_people, "This person is no\nlonger in the list", iconTop = 42.dp, textTop = 98.dp)
    val density = LocalDensity.current
    val titleTop = belowClock(33.dp * boardScale())
    // The lower edge of the short title. Texts are gone by the time they would touch it.
    val limit = with(density) { (titleTop + 2.75.dp).toPx() + WatchType.Title.fontSize.toPx() * 1.25f }
    // Scrolled to the end, the last line is right under the short title.
    val seenEnd = titleTop + with(density) { (WatchType.Title.fontSize.toPx() * 1.25f).toDp() } + 2.75.dp
    val nameShown = remember { mutableFloatStateOf(1f) }
    val compact by remember { derivedStateOf { nameShown.floatValue == 0f } }

    Box(Modifier.fillMaxSize()) {
        WatchPage(scroll = scroll, scrollHint = m.isYou) {
            InitialsBubble(m.initials, m.color, Modifier.at(27.dp).graphicsLayer { alpha = (1f - scroll.value / 12.dp.toPx()).coerceAtLeast(0f) }, size = 32.dp)
            ScreenTitle(m.name, Modifier.at(61.dp).fadeAbove(limit, nameShown), style = watchText(15.sp, FontWeight.Bold), sidePadding = 20.dp)
            StatusText(Presenter.subtitle(m, now(), withFixAge = false), Modifier.at(81.dp).fadeAbove(limit, behind = 0.dp), style = watchText(11.sp, FontWeight.Medium), color = WatchColors.Text, sidePadding = 12.dp)
            val address = m.address.isNotEmpty() && !(m.state == Snapshot.State.AtPlace && m.address == m.place)
            if (address) {
                StatusText(m.address, Modifier.at(96.dp).fadeAbove(limit, behind = 0.dp), style = watchText(10.sp), sidePadding = 12.dp)
            }
            val seen = buildList {
                (m.fixAt ?: s.ts.takeIf { m.hasPosition })?.let { add("Seen ${Format.age(now(), it)}") }
                if (m.battery >= 0) add("Battery ${m.battery}%")
            }.joinToString(" · ")
            if (seen.isNotEmpty()) {
                StatusText(
                    seen,
                    Modifier.at(if (address) 110.dp else 98.dp, endTop = seenEnd.takeIf { !m.isYou }).fadeAbove(limit, behind = 7.5.dp)
                        // On the board it is a little closer to the title than to the button.
                        .graphicsLayer { translationY = -(1f - nameShown.floatValue) * 1.dp.toPx() },
                    style = WatchType.RowDetail, color = WatchColors.TextMuted, sidePadding = 12.dp,
                )
            }
            if (!m.hasPosition) return@WatchPage
            if (!m.isYou) {
                val distance = here?.let { Presenter.distanceTo(m, it) }?.let { Geo.formatDistance(it, isMetric()) }
                PillButton(
                    if (distance == null) "Direction" else if (compact) "Direction\u00A0· ${distance.unbroken()}" else distance.unbroken(),
                    Modifier.at(128.dp).semantics { contentDescription = listOfNotNull("Direction", distance).joinToString(", ") },
                    icon = R.drawable.ic_direction,
                    height = if (compact) 38.dp else 36.dp,
                    style = if (compact) WatchType.Button else WatchType.Title,
                    onClick = openCompass,
                )
            }
            // Under another button it is like a list row: not drawn while the screen's edge would cut it.
            CompositionLocalProvider(LocalEdgeFade provides !m.isYou) {
                PillButton(
                    "Open on phone", Modifier.at(128.dp, gap = 6.dp, plus = if (m.isYou) 0.dp else 44.dp), colors = PillColors.Button, icon = R.drawable.ic_open_on_phone,
                    height = 36.dp, style = watchText(11.sp, FontWeight.Bold),
                ) { openOnPhone(m) }
            }
        }
        // The same name again, only for the eye.
        ScreenTitle(
            m.name,
            Modifier.padding(top = titleTop).graphicsLayer { alpha = if (compact) 1f else 0f }.clearAndSetSemantics {},
        )
    }
}

/** A number stays with its unit when the line is too short. */
private fun String.unbroken() = replace(' ', '\u00A0')

/**
 * Fades an item out as its lower edge gets to [limitPx] from the top of the screen, or with [behind] when its upper
 * edge gets that far above it; [shown] follows its strength.
 */
@Composable
private fun Modifier.fadeAbove(limitPx: Float, shown: MutableFloatState = remember { mutableFloatStateOf(1f) }, behind: Dp? = null): Modifier {
    val range = with(LocalDensity.current) { 5.dp.toPx() }
    val behindPx = behind?.let { with(LocalDensity.current) { it.toPx() } }
    return onGloballyPositioned {
        val edge = it.positionInRoot().y + (behindPx ?: it.size.height.toFloat())
        shown.floatValue = ((edge - limitPx) / range).coerceIn(0f, 1f)
    }
        .graphicsLayer { alpha = shown.floatValue }
}
