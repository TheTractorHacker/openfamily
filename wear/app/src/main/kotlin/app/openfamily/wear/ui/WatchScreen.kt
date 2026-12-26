package app.openfamily.wear.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.ParentDataModifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.ScalingLazyColumnDefaults
import androidx.wear.compose.foundation.lazy.ScalingLazyListScope
import androidx.wear.compose.foundation.lazy.ScalingLazyListState
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.foundation.requestFocusOnHierarchyActive
import androidx.wear.compose.foundation.rotary.RotaryScrollableDefaults
import androidx.wear.compose.foundation.rotary.rotaryScrollable
import androidx.wear.compose.material.PositionIndicator
import androidx.wear.compose.material.Text
import androidx.wear.compose.material.TimeSource
import androidx.wear.compose.material.TimeTextDefaults

/** The clock's source; null = the system clock in the user's 12 or 24 hour format. Screenshot tests set a fixed time. */
val LocalTimeSource = compositionLocalOf<TimeSource?> { null }

/** The clock at the top of every screen. It stays in place while the screen scrolls; what scrolls passes behind it, unseen. */
@Composable
fun BoxScope.TimeHeader(modifier: Modifier = Modifier) {
    val end = belowClock(24.5.dp * boardScale())
    Spacer(
        Modifier.align(Alignment.TopCenter).fillMaxWidth().height(end + 1.5.dp)
            .background(Brush.verticalGradient(0f to WatchColors.Black, end / (end + 1.5.dp) to WatchColors.Black, 1f to Color.Transparent)),
    )
    ClockText(modifier.align(Alignment.TopCenter).padding(top = WatchSizes.TimeTop * boardScale()))
}

/** The time, for a page that puts it somewhere else than the top (`showTime = false`). */
@Composable
fun ClockText(modifier: Modifier = Modifier, style: TextStyle = WatchType.Time) {
    ClockText(clockTime(), modifier, style)
}

/** The clock's text. What reads it is drawn again when the minute changes, also in always-on mode. */
@Composable
internal fun clockTime(): String =
    (LocalTimeSource.current ?: TimeTextDefaults.timeSource(TimeTextDefaults.timeFormat())).currentTime

@Composable
internal fun ClockText(time: String, modifier: Modifier, style: TextStyle) {
    Text(time, modifier = modifier, style = style, color = WatchColors.TextSoft, maxLines = 1)
}

/** The boards are 198 dp high; on a larger watch the empty space grows with the screen, the text and rows do not. */
@Composable
internal fun boardScale(): Float = (LocalConfiguration.current.screenHeightDp / 198f).coerceAtLeast(1f)

/**
 * Turns a board's distance from the top of the screen into padding that also leaves room for the clock when the
 * system text is large: the clock grows, and what is below it moves down by the same amount.
 */
@Composable
internal fun belowClock(top: Dp): Dp {
    val extra = with(LocalDensity.current) { (WatchType.Time.fontSize.toPx() * 1.25f).toDp() } - 12.5.dp
    return top + extra.coerceAtLeast(0.dp)
}

/**
 * Scrolling list of rows: clock fixed on top, crown or bezel scrolling, scroll indicator while moving.
 * Items do not shrink near the edge like the stock list; rows get narrower and fade there instead
 * ([PillRow] and [PillButton] do it themselves, other items use [edgeFade]).
 *
 * [top] is where the first item starts, from the top of the screen; [bottom] is the room left under the last item
 * when scrolled to the end.
 */
@Composable
fun WatchList(
    modifier: Modifier = Modifier,
    top: Dp = 26.dp,
    bottom: Dp = 37.dp,
    gap: Dp = WatchSizes.RowGap,
    state: ScalingLazyListState = rememberScalingLazyListState(initialCenterItemIndex = 0),
    content: ScalingLazyListScope.() -> Unit,
) {
    val ambient = LocalAmbient.current
    Box(modifier.fillMaxSize().background(WatchColors.Black)) {
        CompositionLocalProvider(LocalEdgeFade provides true) {
            ScalingLazyColumn(
                modifier = Modifier.fillMaxSize(),
                state = state,
                contentPadding = PaddingValues(top = belowClock(top * boardScale()), bottom = bottom),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(gap, Alignment.Top),
                scalingParams = ScalingLazyColumnDefaults.scalingParams(edgeScale = 1f, edgeAlpha = 1f),
                autoCentering = null,
                content = content,
            )
        }
        TimeHeader()
        if (!ambient) PositionIndicator(scalingLazyListState = state)
    }
}

/** Marks where things go on a [WatchPage]. */
interface WatchPageScope {
    /**
     * Puts this item [top] from the top of the board (the board's px value divided by two). If what is above it has
     * grown (large system text), it moves down instead and stays [gap] away.
     */
    fun Modifier.at(top: Dp, gap: Dp = 3.dp): Modifier
}

private data class AtTop(val top: Dp, val gap: Dp) : ParentDataModifier {
    override fun Density.modifyParentData(parentData: Any?): Any = this@AtTop
}

private object WatchPageScopeInstance : WatchPageScope {
    override fun Modifier.at(top: Dp, gap: Dp): Modifier = this then AtTop(top, gap)
}

/**
 * A page with a message and at most a few buttons ("Sent", "No answer"), or a picture such as the direction dial.
 * Give every item its place with [WatchPageScope.at]; items are centered. The page scrolls (crown too) only when
 * large text or a small watch makes it taller than the screen.
 */
@Composable
fun WatchPage(
    modifier: Modifier = Modifier,
    bottom: Dp = 26.dp,
    showTime: Boolean = true,
    scroll: ScrollState = rememberScrollState(),
    content: @Composable WatchPageScope.() -> Unit,
) {
    val ambient = LocalAmbient.current
    val focus = remember { FocusRequester() }
    val scale = boardScale()
    // On a round screen the last lines need the page to scroll before they reach the very bottom.
    val usable = if (LocalConfiguration.current.isScreenRound) 0.9f else 1f
    // How much the clock grew with the system text; nothing on the page may start above its end.
    val firstTop = if (showTime) belowClock(24.5.dp * scale) else 0.dp
    Box(modifier.fillMaxSize().background(WatchColors.Black)) {
        Layout(
            content = { WatchPageScopeInstance.content() },
            modifier = Modifier
                .fillMaxSize()
                .requestFocusOnHierarchyActive()
                .rotaryScrollable(RotaryScrollableDefaults.behavior(scroll), focus)
                .verticalScroll(scroll),
        ) { items, constraints ->
            val loose = constraints.copy(minWidth = 0, minHeight = 0)
            var end = firstTop.roundToPx()
            // Line heights are rounded up to whole pixels: that much overlap is not growth.
            val slack = 1.dp.roundToPx()
            val placed = items.map { item ->
                val at = item.parentData as? AtTop
                val p = item.measure(loose)
                val wanted = at?.let { (it.top * scale).roundToPx() } ?: end
                val y = if (end <= wanted + slack) wanted else end + (at?.gap ?: 0.dp).roundToPx()
                end = y + p.height
                p to y
            }
            // The room at the end is only needed once the page has to scroll.
            val height = if (end <= constraints.minHeight * usable) constraints.minHeight else end + bottom.roundToPx()
            layout(constraints.maxWidth, height) {
                placed.forEach { (p, y) -> p.place((constraints.maxWidth - p.width) / 2, y) }
            }
        }
        if (showTime) TimeHeader()
        if (!ambient) PositionIndicator(scrollState = scroll)
    }
}

/** Screen title under the clock; read out as a heading. */
@Composable
fun ScreenTitle(
    text: String,
    modifier: Modifier = Modifier,
    style: TextStyle = WatchType.Title,
    color: Color = WatchColors.Text,
    // Enough for the round edge right under the clock; titles further down can use less.
    sidePadding: Dp = 36.dp,
) {
    StatusText(text, modifier.semantics { heading() }, style = style, color = color, sidePadding = sidePadding)
}
