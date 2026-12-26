package app.openfamily.wear.ui

import androidx.compose.foundation.Canvas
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
import androidx.compose.foundation.layout.size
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
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.ParentDataModifier
import androidx.compose.ui.layout.Placeable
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
import kotlin.math.max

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

/** The system text is clearly larger than on the boards. */
@Composable
internal fun largeText(): Boolean = LocalDensity.current.fontScale > 1.05f

/** The boards are 198 dp high; on a larger watch the empty space grows with the screen, the text and rows do not. */
@Composable
internal fun boardScale(): Float = (LocalConfiguration.current.screenHeightDp / 198f).coerceAtLeast(1f)

/**
 * Turns a board's distance from the top of the screen into padding that also leaves room for the clock when the
 * system text is large: the clock grows, and what is below it moves down by the same amount.
 */
@Composable
internal fun belowClock(top: Dp): Dp {
    return top + LocalDensity.current.clockGrowth()
}

/** How much taller than on the boards the clock is because of the system text size. */
internal fun Density.clockGrowth(): Dp = ((WatchType.Time.fontSize.toPx() * 1.25f).toDp() - 12.5.dp).coerceAtLeast(0.dp)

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
     * Puts this item [top] from the top of the board (the board's px value divided by two), and [plus] below that; on a
     * larger watch [top] grows with the screen, [plus] does not. If what is above it has grown (large system text), it
     * moves down instead and stays [gap] away.
     *
     * When the page would not fit the screen, items close up and pictures give way: [shrinkTo] is the smallest size of
     * this one, and [droppable] leaves it out if that is still not enough.
     *
     * [endTop]: on a page that scrolls, scrolling to the end brings the top of this item that far from the screen's top.
     */
    fun Modifier.at(top: Dp, gap: Dp = 3.dp, plus: Dp = 0.dp, shrinkTo: Dp? = null, droppable: Boolean = false, endTop: Dp? = null): Modifier
}

internal data class AtTop(val top: Dp, val gap: Dp, val plus: Dp, val shrinkTo: Dp?, val droppable: Boolean, val endTop: Dp?) : ParentDataModifier {
    val flexible get() = shrinkTo != null || droppable
    override fun Density.modifyParentData(parentData: Any?): Any = ((parentData as? PageItem) ?: PageItem()).copy(at = this@AtTop)
}

/** What a [WatchPage] knows about one of its items. */
internal data class PageItem(val at: AtTop? = null, val need: RoundNeed? = null)

private object WatchPageScopeInstance : WatchPageScope {
    override fun Modifier.at(top: Dp, gap: Dp, plus: Dp, shrinkTo: Dp?, droppable: Boolean, endTop: Dp?): Modifier =
        this then AtTop(top, gap, plus, shrinkTo, droppable, endTop)
}

/**
 * A page with a message and at most a few buttons ("Sent", "No answer"), or a picture such as the direction dial.
 * Give every item its place with [WatchPageScope.at]; items are centered. When large text or a small watch leaves
 * something behind the round edge, the items close up, pictures shrink or go, and if that is not enough the page
 * scrolls (crown too) until the last item is whole; [scrollHint] then shows an arrow at the bottom.
 *
 * Whether it scrolls is worked out from what the items need, never from how wide a button is just now: a button gets
 * wider on its way up, and the page must not stop scrolling because of that.
 */
@Composable
fun WatchPage(
    modifier: Modifier = Modifier,
    showTime: Boolean = true,
    scrollHint: Boolean = true,
    scroll: ScrollState = rememberScrollState(),
    content: @Composable WatchPageScope.() -> Unit,
) {
    val ambient = LocalAmbient.current
    val focus = remember { FocusRequester() }
    val scale = boardScale()
    val round = LocalConfiguration.current.isScreenRound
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
            val screen = constraints.minHeight
            val loose = constraints.copy(minWidth = 0, minHeight = 0)
            val info = items.map { (it.parentData as? PageItem) ?: PageItem() }
            // Pictures are measured last, once their size is settled.
            val placeables = arrayOfNulls<Placeable>(items.size)
            val heights = IntArray(items.size) { i ->
                if (info[i].at?.flexible == true) items[i].maxIntrinsicHeight(constraints.maxWidth)
                else items[i].measure(loose).also { placeables[i] = it }.height
            }

            /** The top of every item, in the boards' places or, when [spread] is given, close together. */
            fun tops(heights: IntArray, spread: Int?): IntArray {
                var end = firstTop.roundToPx()
                // Line heights are rounded up to whole pixels: that much overlap is not growth.
                val slack = 1.dp.roundToPx()
                var first = true
                return IntArray(items.size) { i ->
                    val at = info[i].at
                    val gap = (at?.gap ?: 0.dp).roundToPx()
                    val wanted = at?.let { (it.top * scale + it.plus).roundToPx() } ?: end
                    val y = when {
                        heights[i] == 0 && spread != null -> end
                        spread != null -> end + (gap - 2.dp.roundToPx()).coerceAtLeast(0) + if (first) 0 else spread
                        // A gap wider than usual is needed for what is drawn outside an item (the halo of a round button).
                        end + (gap - 3.dp.roundToPx()).coerceAtLeast(0) <= wanted + slack -> wanted
                        else -> end + gap
                    }
                    if (heights[i] > 0) first = false
                    end = y + heights[i]
                    y
                }
            }

            /** How far the page has to scroll until every item was clear of the lower edge. */
            fun missing(tops: IntArray, heights: IntArray): Int = items.indices.maxOfOrNull { i ->
                val need = info[i].need ?: RoundNeed { y, h, s, _ -> y + h + 3.dp.toPx() <= s }
                val from = tops[i]
                (0..from + heights[i]).firstOrNull { up -> with(need) { fits(from - up, heights[i], screen, round) } } ?: 0
            } ?: 0

            var used = heights
            var y = tops(used, null)
            var more = missing(y, used)
            if (more > 0 && info.any { it.at?.flexible == true }) {
                val small = IntArray(items.size) { i -> info[i].at?.shrinkTo?.roundToPx()?.coerceAtMost(heights[i]) ?: heights[i] }
                val least = IntArray(items.size) { i -> if (info[i].at?.droppable == true) 0 else small[i] }
                used = (0..SHRINK_STEPS).map { step -> IntArray(items.size) { i -> heights[i] - (heights[i] - small[i]) * step / SHRINK_STEPS } }
                    .firstOrNull { missing(tops(it, 0), it) == 0 } ?: least
                val spread = (MAX_SPREAD.roundToPx() downTo 0).firstOrNull { missing(tops(used, it), used) == 0 } ?: 0
                y = tops(used, spread)
                more = missing(y, used)
            }
            if (more > 0) info.forEachIndexed { i, it -> it.at?.endTop?.let { e -> more = max(more, y[i] - e.roundToPx()) } }
            items.forEachIndexed { i, item ->
                // A picture takes the room it is given; 0 leaves it out.
                if (placeables[i] == null && used[i] > 0) {
                    placeables[i] = item.measure(if (used[i] < heights[i]) loose.copy(maxWidth = used[i], maxHeight = used[i]) else loose)
                }
            }
            layout(constraints.maxWidth, screen + more) {
                placeables.forEachIndexed { i, p -> p?.place((constraints.maxWidth - p.width) / 2, y[i]) }
            }
        }
        if (showTime) TimeHeader()
        if (scrollHint && !ambient) MoreBelow(scroll, Modifier.align(Alignment.BottomCenter))
        if (!ambient) PositionIndicator(scrollState = scroll)
    }
}

private val MAX_SPREAD = 6.dp
private const val SHRINK_STEPS = 6

/** A small arrow at the bottom of a page that goes on below the screen; gone once the page was moved. */
@Composable
private fun MoreBelow(scroll: ScrollState, modifier: Modifier) = Canvas(modifier.size(26.dp, 11.dp)) {
    if (scroll.value > 0 || scroll.maxValue == 0 || scroll.maxValue == Int.MAX_VALUE) return@Canvas
    drawRect(Brush.verticalGradient(0f to Color.Transparent, 0.4f to WatchColors.Black))
    val stroke = Stroke(1.5.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round)
    val arrow = Path().apply {
        moveTo(center.x - 5.dp.toPx(), 4.dp.toPx())
        lineTo(center.x, 8.dp.toPx())
        lineTo(center.x + 5.dp.toPx(), 4.dp.toPx())
    }
    drawPath(arrow, WatchColors.TextSoft, style = stroke)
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
