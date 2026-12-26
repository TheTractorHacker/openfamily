package app.openfamily.wear.logic

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** Where things fit on a round screen. All values in pixels. Pure functions, unit tested. */
object RoundGeometry {
    /** Top and bottom of the band where rows are fully shown, as a part of the screen height: from under the clock to 340 of 396. */
    const val BAND_TOP = 52f / 396f
    const val BAND_BOTTOM = 340f / 396f

    const val MAX_INSET = 0.18f

    /**
     * Space to leave on each side of a row. Wide rows get [sideMargin]; a row near the top or bottom gets more, so
     * that its [corner] circles stay [rimMargin] inside the screen's edge. Never more than [MAX_INSET] of the width: rows that
     * would need more are outside the band and fading, and must not be squeezed into more lines.
     */
    fun rowInset(
        top: Float, height: Float, corner: Float, screenWidth: Float, screenHeight: Float,
        sideMargin: Float, rimMargin: Float, round: Boolean,
    ): Int {
        val side = ceil(sideMargin)
        if (!round) return side.toInt()
        val limit = max(side, screenWidth * MAX_INSET)
        val half = halfWidth(top, height, corner, screenWidth, screenHeight, rimMargin) ?: return limit.toInt()
        return ceil(screenWidth / 2 - half - 0.01f).coerceIn(side, limit).toInt()
    }

    /** Half the width of the widest row that stays inside the round edge there; null when none does. */
    private fun halfWidth(top: Float, height: Float, corner: Float, screenWidth: Float, screenHeight: Float, rimMargin: Float): Float? {
        val r = min(corner, height / 2)
        val centre = screenHeight / 2
        // Distance from the middle of the screen to the row's furthest corner circle.
        val dy = max(abs(top + r - centre), abs(top + height - r - centre))
        val reach = min(screenWidth, screenHeight) / 2 - rimMargin - r
        return if (reach <= dy) null else sqrt(reach * reach - dy * dy) + r
    }

    /** Whether a button there is wide enough to show [content] (its label and paddings) and inside the round edge. */
    fun buttonFits(
        top: Float, height: Float, corner: Float, content: Float, screenWidth: Float, screenHeight: Float,
        sideMargin: Float, rimMargin: Float, round: Boolean,
    ): Boolean {
        if (!round) return top + height + rimMargin <= screenHeight
        val half = halfWidth(top, height, corner, screenWidth, screenHeight, rimMargin) ?: return false
        // It is never drawn narrower than this, so below it the edge would cut its corners.
        if (half < screenWidth * (0.5f - MAX_INSET)) return false
        return screenWidth - 2 * rowInset(top, height, corner, screenWidth, screenHeight, sideMargin, rimMargin, true) >= content
    }

    /** Whether a centered line of text [width] wide that ends at [bottom] is clear of the lower edge by [margin]. */
    fun lineFits(bottom: Float, width: Float, screenWidth: Float, screenHeight: Float, margin: Float, round: Boolean): Boolean {
        val below = bottom - screenHeight / 2
        if (!round || below <= 0) return bottom + margin <= screenHeight
        return hypot(below, width / 2) <= min(screenWidth, screenHeight) / 2 - margin
    }

    /**
     * How strongly a row is drawn: 1 inside the band, 0 for one that is mostly outside it.
     *
     * At the top it is gone well before the clock would cut it in two. [clockGrowth]: how much further down the clock
     * reaches because of large system text. At the bottom, larger text ([textScale]) leaves fewer rows on the screen, so
     * there the next one shows as far as the screen's edge. [keepAtBottom] rows (SOS) never fade at the bottom.
     */
    fun rowAlpha(
        top: Float, height: Float, screenHeight: Float,
        clockGrowth: Float = 0f, textScale: Float = 1f, keepAtBottom: Boolean = false,
    ): Float {
        val from = screenHeight * BAND_TOP + clockGrowth
        val low = screenHeight * BAND_BOTTOM
        val to = low + (screenHeight - low) * ((textScale - 1f) / 0.15f).coerceIn(0f, 1f)
        // A row taller than the band counts as whole when it fills the band (large system text).
        val whole = min(height, low - from)
        if (whole <= 0f) return 0f
        val atTop = (min(top + height, screenHeight) - max(top, from)).coerceAtMost(whole) / whole
        val atBottom = (min(top + height, to) - top.coerceAtLeast(from)).coerceAtMost(whole) / whole
        val fadeTop = if (top >= from) 1f else ((atTop - 0.85f) / 0.1f).coerceIn(0f, 1f)
        val fadeBottom = when {
            keepAtBottom -> 1f
            // With large text any part of the next row says that there is more.
            textScale > 1.05f && top < to -> ((atBottom - 0.05f) / 0.2f).coerceIn(0.5f, 1f)
            else -> ((atBottom - 0.45f) / 0.4f).coerceIn(0f, 1f)
        }
        return min(fadeTop, fadeBottom)
    }
}
