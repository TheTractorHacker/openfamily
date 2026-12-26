package app.openfamily.wear.logic

import kotlin.math.abs
import kotlin.math.ceil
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
        val radius = min(screenWidth, screenHeight) / 2
        val r = min(corner, height / 2)
        val centre = screenHeight / 2
        // Distance from the middle of the screen to the row's furthest corner circle.
        val dy = max(abs(top + r - centre), abs(top + height - r - centre))
        val reach = radius - rimMargin - r
        val limit = max(side, screenWidth * MAX_INSET)
        if (reach <= dy) return limit.toInt()
        val half = sqrt(reach * reach - dy * dy) + r
        return ceil(screenWidth / 2 - half - 0.01f).coerceIn(side, limit).toInt()
    }

    /** 1 for a row inside the band, 0 for one that is more than half outside it. */
    fun rowAlpha(top: Float, height: Float, screenHeight: Float): Float {
        val from = screenHeight * BAND_TOP
        val to = screenHeight * BAND_BOTTOM
        val shown = min(top + height, to) - max(top, from)
        // A row taller than the band counts as whole when it fills the band (large system text).
        val whole = min(height, to - from)
        if (whole <= 0f) return 0f
        return ((shown / whole - 0.45f) / 0.4f).coerceIn(0f, 1f)
    }
}
