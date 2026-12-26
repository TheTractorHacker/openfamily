package app.openfamily.wear

import app.openfamily.wear.logic.RoundGeometry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.hypot

/** Row widths on a round screen, checked against the approved boards (396 px, 32 px side margin, 10 px from the rim). */
class RoundGeometryTest {
    private fun left(top: Int, height: Int, corner: Int = height / 2, round: Boolean = true) =
        RoundGeometry.rowInset(top.toFloat(), height.toFloat(), corner.toFloat(), 396f, 396f, 32f, 10f, round)

    @Test fun `rows are as wide as on the boards`() {
        assertEquals(32, left(86, 76)) // Home: People
        assertEquals(44, left(254, 76)) // Home: SOS
        assertEquals(43, left(66, 80)) // Home, scrolled: Sharing
        assertEquals(37, left(242, 80)) // Home, scrolled: Alerts
        assertEquals(54, left(268, 72)) // Phone not connected: SOS
        assertEquals(49, left(260, 76)) // People, third row
        assertEquals(46, left(264, 66)) // Quick reply, third row
        assertEquals(51, left(270, 66)) // Quick reply sent, third row
        assertEquals(38, left(74, 74)) // Quick reply, scrolled
        assertEquals(43, left(256, 72)) // Person: distance button
        assertEquals(32, left(206, 104, 34)) // Alerts, second row
    }

    @Test fun `a square screen keeps the side margin`() = assertEquals(32, left(300, 76, round = false))

    @Test fun `corners stay inside every watch size`() {
        for (size in listOf(384f, 396f, 454f, 480f)) for (top in 0..(size.toInt() - 76)) {
            val inset = RoundGeometry.rowInset(top.toFloat(), 76f, 38f, size, size, 32f, 10f, true)
            val most = (size * RoundGeometry.MAX_INSET).toInt()
            assertTrue(inset in 32..most)
            if (inset < most) {
                val dx = size / 2 - inset - 38
                val dy = maxOf(size / 2 - top - 38, top + 38 - size / 2)
                assertTrue("size $size top $top", hypot(dx, dy) + 38 <= size / 2 - 10 + 0.1f)
            }
        }
    }

    @Test fun `rows fade only outside the band`() {
        assertEquals(1f, RoundGeometry.rowAlpha(86f, 76f, 396f), 0f)
        assertEquals(1f, RoundGeometry.rowAlpha(268f, 72f, 396f), 0f) // ends exactly at the bottom of the band
        assertEquals(0f, RoundGeometry.rowAlpha(338f, 76f, 396f), 0f) // the next row under the last visible one
        assertEquals(0f, RoundGeometry.rowAlpha(-18f, 76f, 396f), 0f) // the one before, under the clock
        assertEquals(1f, RoundGeometry.rowAlpha(-50f, 500f, 396f), 0f) // taller than the screen: never lost
    }
}
