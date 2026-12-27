package app.openfamily.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.layout.ParentDataModifier
import androidx.compose.ui.layout.findRootCoordinates
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.node.GlobalPositionAwareModifierNode
import androidx.compose.ui.node.LayoutModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.invalidateMeasurement
import androidx.compose.ui.node.requireDensity
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.constrainWidth
import androidx.compose.ui.unit.dp
import app.openfamily.wear.logic.RoundGeometry

/**
 * Gives a full-width row the width the mockups give it: [WatchSizes.SideMargin] on each side, and narrower near the
 * top and bottom of a round screen so its rounded corners ([corner]) stay inside the rim. In a [WatchList], a row that
 * has mostly scrolled past the top or bottom of the visible band disappears instead of being cut by the screen edge.
 *
 * It follows the row's place on the screen without recomposing anything; only a row whose width changes is measured
 * again. On a square screen the row just keeps the side margin. [keepAtBottom]: never fades at the bottom.
 */
@Composable
fun Modifier.roundRow(corner: Dp, fit: RowFit? = null, keepAtBottom: Boolean = false): Modifier =
    this then RoundRowElement(corner, LocalConfiguration.current.isScreenRound, LocalEdgeFade.current, fit, keepAtBottom)

/** How much narrower than its widest a row is right now, for [RowTexts] inside it. Written and read while measuring. */
class RowFit {
    internal var lostPx = 0
    /** Width of the first text when it is on one line. */
    internal var textPx = 0
}

/**
 * The lines of text in a row, one under the other. A text gets the lines it needs in the widest place of the screen
 * and no more: near the edge, where the row is narrower, it is cut short instead of wrapping, or the row would grow
 * there, be pushed further to the edge and stay that way.
 *
 * [hasShort]: the last item is a shorter form of the one before it, shown instead of it where the row is too narrow.
 */
@Composable
internal fun RowTexts(fit: RowFit, modifier: Modifier = Modifier, hasShort: Boolean = false, content: @Composable () -> Unit) = Layout(content, modifier) { all, constraints ->
    val items = when {
        !hasShort -> all
        fit.lostPx > 0 && all[all.lastIndex - 1].maxIntrinsicWidth(Constraints.Infinity) > constraints.maxWidth -> all.filterIndexed { i, _ -> i != all.lastIndex - 1 }
        else -> all.dropLast(1)
    }
    fit.textPx = items.firstOrNull()?.maxIntrinsicWidth(Constraints.Infinity) ?: 0
    val placed = items.map { item ->
        val c = constraints.copy(minHeight = 0)
        item.measure(if (fit.lostPx <= 0 || !c.hasBoundedWidth) c else c.copy(maxHeight = item.minIntrinsicHeight(c.maxWidth + fit.lostPx)))
    }
    // As high as with the long form, or the row would change its height, and with it its place, on the way.
    val spare = if (hasShort && items.last() === all.last()) {
        (all[all.lastIndex - 1].minIntrinsicHeight(constraints.maxWidth + fit.lostPx) - placed.last().height).coerceAtLeast(0)
    } else 0
    layout(constraints.constrainWidth(placed.maxOfOrNull { it.width } ?: 0), placed.sumOf { it.height } + spare) {
        var y = spare / 2
        placed.forEach { it.place(0, y); y += it.height }
    }
}

/** For text and other items: only the fading of [roundRow], no width change. Does nothing outside a [WatchList]. */
@Composable
fun Modifier.edgeFade(): Modifier =
    if (LocalEdgeFade.current) this then RoundRowElement(corner = null, round = false, fade = true, fit = null, keep = false) else this

/**
 * Fixed room for a one-line text item in a list, as on the boards: text lines are rounded up to whole pixels, which
 * would push every row under them down. Taller text (large system text, two lines) still gets all the room it needs.
 */
fun Modifier.slot(height: Dp): Modifier = layout { measurable, constraints ->
    val p = measurable.measure(constraints)
    val want = height.roundToPx()
    val h = if (p.height <= want + 1.dp.roundToPx()) want else p.height
    layout(p.width, h) { p.place(0, 0) }
}

/** True inside a [WatchList]. Pages show everything at full strength. */
internal val LocalEdgeFade = staticCompositionLocalOf { false }

private data class RoundRowElement(val corner: Dp?, val round: Boolean, val fade: Boolean, val fit: RowFit?, val keep: Boolean) : ModifierNodeElement<RoundRowNode>() {
    override fun create() = RoundRowNode(corner, round, fade, fit, keep)
    override fun update(node: RoundRowNode) = node.update(corner, round, fade, fit, keep)
    override fun InspectorInfo.inspectableProperties() { name = "roundRow" }
}

private class RoundRowNode(var corner: Dp?, var round: Boolean, var fade: Boolean, var fit: RowFit?, var keep: Boolean) :
    Modifier.Node(), LayoutModifierNode, GlobalPositionAwareModifierNode {
    private var insetPx = -1
    private var visible by mutableFloatStateOf(1f)

    fun update(corner: Dp?, round: Boolean, fade: Boolean, fit: RowFit?, keep: Boolean) {
        this.keep = keep
        this.fit = fit
        this.corner = corner
        this.round = round
        this.fade = fade
        insetPx = -1
        if (!fade) visible = 1f
        invalidateMeasurement()
    }

    override fun MeasureScope.measure(measurable: Measurable, constraints: Constraints): MeasureResult {
        val inset = when {
            corner == null || !constraints.hasBoundedWidth -> 0
            insetPx >= 0 -> insetPx
            else -> WatchSizes.SideMargin.roundToPx()
        }
        fit?.lostPx = 2 * (inset - WatchSizes.SideMargin.roundToPx())
        val child = if (corner == null) constraints else {
            val w = constraints.constrainWidth(constraints.maxWidth - 2 * inset)
            constraints.copy(minWidth = if (constraints.hasBoundedWidth) w else constraints.minWidth, maxWidth = w)
        }
        val p = measurable.measure(child)
        // The row keeps its full-width slot, so a width change never moves its neighbours.
        val width = if (corner != null && constraints.hasBoundedWidth) constraints.maxWidth else p.width
        return layout(width, p.height) {
            p.placeWithLayer((width - p.width) / 2, 0) { alpha = visible }
        }
    }

    override fun onGloballyPositioned(coordinates: LayoutCoordinates) {
        if (!coordinates.isAttached) return
        val screen = coordinates.findRootCoordinates().size
        val top = coordinates.positionInRoot().y
        val height = coordinates.size.height.toFloat()
        if (screen.width == 0 || height == 0f) return
        with(requireDensity()) {
            corner?.let { c ->
                val inset = RoundGeometry.rowInset(
                    top = top, height = height, corner = c.toPx(), screenWidth = screen.width.toFloat(), screenHeight = screen.height.toFloat(),
                    sideMargin = WatchSizes.SideMargin.toPx(), rimMargin = WatchSizes.RimMargin.toPx(), round = round,
                )
                if (inset != insetPx) {
                    insetPx = inset
                    invalidateMeasurement()
                }
            }
        }
        if (fade) {
            val v = with(requireDensity()) { RoundGeometry.rowAlpha(top, height, screen.height.toFloat(), clockGrowth().toPx(), fontScale, keep) }
            if (v != visible) visible = v
        }
    }
}

/** What a [WatchPage] item needs to be shown whole near the round lower edge. */
internal fun interface RoundNeed {
    /** Whether the item, with its top at [y] and [height] high, is clear of the edge of a [screen] pixels high screen. */
    fun Density.fits(y: Int, height: Int, screen: Int, round: Boolean): Boolean
}

/** Tells the [WatchPage] around this item what it needs. */
internal data class NeedsRoom(val need: RoundNeed) : ParentDataModifier {
    override fun Density.modifyParentData(parentData: Any?): Any = ((parentData as? PageItem) ?: PageItem()).copy(need = need)
}

/** The lines of a centered text, as last measured. */
internal class TextNeed : RoundNeed {
    var lines: TextLayoutResult? = null

    override fun Density.fits(y: Int, height: Int, screen: Int, round: Boolean): Boolean {
        val t = lines ?: return y + height <= screen
        return (0 until t.lineCount).all { i ->
            // Without the spare room under the letters.
            val bottom = t.getLineBottom(i) - 0.15f * (t.getLineBottom(i) - t.getLineTop(i))
            RoundGeometry.lineFits(y + bottom, t.getLineRight(i) - t.getLineLeft(i), screen.toFloat(), screen.toFloat(), 3.dp.toPx(), round)
        }
    }
}

/** A button's label; [extra] is what the button has besides it. */
internal class ButtonNeed(private val corner: Dp, private val extra: Dp, private val fit: RowFit) : RoundNeed {
    override fun Density.fits(y: Int, height: Int, screen: Int, round: Boolean): Boolean {
        val widest = screen - 2 * WatchSizes.SideMargin.toPx()
        // A label that needs two lines anyway: most of the width will do.
        val content = (fit.textPx + extra.toPx() + 1).let { if (it > widest) widest * 0.85f else it }
        return RoundGeometry.buttonFits(
            y.toFloat(), height.toFloat(), corner.toPx(), content, screen.toFloat(), screen.toFloat(),
            WatchSizes.SideMargin.toPx(), WatchSizes.RimMargin.toPx(), round,
        )
    }
}
