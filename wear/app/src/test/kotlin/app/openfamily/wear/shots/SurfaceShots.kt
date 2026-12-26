package app.openfamily.wear.shots

import android.content.Context
import android.graphics.drawable.GradientDrawable
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.children
import androidx.test.core.app.ApplicationProvider
import androidx.wear.protolayout.DeviceParametersBuilders.DeviceParameters
import androidx.wear.protolayout.DeviceParametersBuilders.SCREEN_SHAPE_ROUND
import androidx.wear.protolayout.LayoutElementBuilders
import androidx.wear.tiles.renderer.TileRenderer
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.Presenter
import app.openfamily.wear.logic.Surfaces
import app.openfamily.wear.tile.CircleTileLayout
import app.openfamily.wear.tile.NearestComplicationService
import app.openfamily.wear.ui.HomeContent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import java.time.Instant

/** What the system draws for Orbitly outside the app: the tile (with the real tile renderer) and the complication's data. */
class SurfaceShots : WatchShots() {
    private fun tile(name: String, snap: Snapshot?, here: Presenter.Here? = ShotData.here, watch: Watch = Watch.Board, fontScale: Float = 1f) {
        val device = DeviceParameters.Builder().setScreenWidthDp(watch.dp).setScreenHeightDp(watch.dp).setScreenDensity(2f)
            .setScreenShape(SCREEN_SHAPE_ROUND).setFontScale(fontScale).build()
        val content = Surfaces.tile(snap, here, System.currentTimeMillis(), metric = false)
        var drawn: View? = null
        shot(name, watch = watch, fontScale = fontScale) {
            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { ctx ->
                    FrameLayout(ctx).also { parent ->
                        val layout = LayoutElementBuilders.Layout.fromLayoutElement(CircleTileLayout(ctx.packageName, device).build(content))
                        drawn = TileRenderer(ctx, { it.run() }, {}).inflateAsync(layout, CircleTileLayout.resources(), parent).get().also(::roundCorners)
                    }
                },
            )
        }
        // The renderer leaves out what it cannot draw instead of failing.
        assertTrue("nothing drawn", (drawn as? ViewGroup)!!.childCount > 0)
    }

    /**
     * The renderer rounds a box without a border by clipping it, which the JVM's software drawing ignores: draw the
     * same corner here, or every circle in the pictures would be a square.
     */
    private fun roundCorners(view: View) {
        val square = view.background as? GradientDrawable
        if (view.clipToOutline && square != null) {
            view.addOnLayoutChangeListener { v, _, _, _, _, _, _, _, _ ->
                // Only the circles have no border; rows are drawn right as they are.
                if (v.width == v.height) v.background = GradientDrawable().apply { shape = GradientDrawable.OVAL; color = square.color }
            }
        }
        (view as? ViewGroup)?.children?.forEach(::roundCorners)
    }

    private fun all(name: String, snap: Snapshot?, here: Presenter.Here? = ShotData.here) {
        tile(name, snap, here)
        tile("192/$name", snap, here, Watch.Small)
        tile("227/$name", snap, here, Watch.Large)
        tile("text130/$name", snap, here, fontScale = 1.3f)
        tile("text130/192/$name", snap, here, Watch.Small, fontScale = 1.3f)
    }

    @Test fun tile() = all("WearTile", ShotData.snapshot())
    @Test fun tileWaiting() = all("WearTileWaiting", null)
    @Test fun tileNobody() = all("extra/TileNobody", ShotData.snapshot(members = listOf(ShotData.alex)))
    @Test fun tileLongNames() = all(
        "extra/TileLongNames",
        ShotData.snapshot(
            members = listOf(
                ShotData.sam.copy(name = "Maximiliana Featherstone", initials = "MF", color = 0xFF1D4ED8.toInt(), fixAt = System.currentTimeMillis() - 23 * 3_600_000L),
                ShotData.jordan,
            ),
            unread = 128,
        ),
    )
    @Test fun tileOnePerson() = all("extra/TileOnePerson", ShotData.snapshot(members = listOf(ShotData.sam), unread = 0), here = null)

    /** Always-on mode: the age moves on with the clock although the phone sent nothing. */
    @Test fun ambientAgeFollowsTheClock() {
        // Ten seconds short of 3 minutes: the app reads the real clock, so the test has to wait for them.
        val turns = System.currentTimeMillis() + 10_000
        val snap = ShotData.snapshot(members = listOf(ShotData.alex, ShotData.sam.copy(fixAt = turns - 3 * ShotData.MINUTE)))
        shot("extra/AmbientMinuteLater", ambient = true, act = {
            compose.onNodeWithText("2 min ago").assertIsDisplayed()
            Thread.sleep((turns + 100 - System.currentTimeMillis()).coerceAtLeast(0))
            clock.value = "10:10"
            repeat(5) { compose.mainClock.advanceTimeBy(100); compose.waitForIdle() }
            compose.onNodeWithText("3 min ago").assertIsDisplayed()
        }) { HomeContent(snap, connected = true, restored = true, here = { null }, go = {}) }
    }

    @Test fun complicationData() {
        val app = ApplicationProvider.getApplicationContext<Context>()
        val now = Instant.now()
        val tap = NearestComplicationService.openApp(app)
        val short = NearestComplicationService.data(ComplicationType.SHORT_TEXT, Surfaces.Lines("Sam", "2m", "d"), tap) as ShortTextComplicationData
        assertEquals("Sam", short.text.getTextAt(app.resources, now).toString())
        assertEquals("2m", short.title!!.getTextAt(app.resources, now).toString())
        assertNull("the boards show no icon", short.monochromaticImage)
        assertNotNull(short.tapAction)
        val long = NearestComplicationService.data(ComplicationType.LONG_TEXT, Surfaces.Lines("Sam, 2 min ago", "Sharing on", "d"), tap) as LongTextComplicationData
        assertEquals("Sam, 2 min ago", long.text.getTextAt(app.resources, now).toString())
        assertEquals("Sharing on", long.title!!.getTextAt(app.resources, now).toString())
        assertEquals("app.openfamily.wear.MainActivity", shadowOf(long.tapAction!!).savedIntent.component!!.className)
    }
}
