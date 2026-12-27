package app.openfamily.wear.shots

import android.app.Application
import android.content.pm.ActivityInfo
import android.graphics.BitmapFactory
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.wear.compose.material.TimeSource
import app.openfamily.wear.ui.LocalTimeSource
import app.openfamily.wear.ui.OrbitlyTheme
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.RoborazziTaskType
import com.github.takahirom.roborazzi.captureRoboImage
import org.junit.Rule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import kotlin.math.abs

/**
 * Base of the screenshot tests: draws a composable on a round watch on the JVM and writes a PNG.
 *
 * Add one: a `@Test` in a class that extends this one, `shot("WearHome") { HomeContent(...) }`, with data from
 * [ShotData]. Name the picture like its board. The clock always says 10:09.
 *
 * Run from `wear/`: `./gradlew :app:testDebugUnitTest -Pshots -PshotsDir=<folder> [-PshotsRefs=<folder with <name>.png>]`,
 * plus `--tests '*HomeShots*'` for some of them. Without `-PshotsDir` they go to `app/build/shots`. With
 * `-PshotsRefs`, `compare/<name>.png` puts the board, the screen and their difference side by side and the test
 * output has the share of pixels that differ. Nothing fails on a difference: look at the pictures.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class, qualifiers = "w198dp-h198dp-small-notlong-round-watch-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
abstract class WatchShots {
    @get:Rule
    val compose = createEmptyComposeRule()

    enum class Watch(val dp: Int) { Small(192), Board(198), Large(227) }

    /**
     * Draws [content] and writes `<name>.png`. [act] runs once the screen has settled (scroll, press); time then
     * moves on by [settleMs], which also lets the scroll indicator fade.
     */
    @OptIn(ExperimentalRoborazziApi::class, ExperimentalTestApi::class)
    fun shot(
        name: String,
        ambient: Boolean = false,
        watch: Watch = Watch.Board,
        fontScale: Float = 1f,
        settleMs: Long = 4_000,
        act: () -> Unit = {},
        content: @Composable () -> Unit,
    ) {
        RuntimeEnvironment.setQualifiers("+w${watch.dp}dp-h${watch.dp}dp")
        RuntimeEnvironment.setFontScale(fontScale)
        val app = ApplicationProvider.getApplicationContext<Application>()
        // A bare activity, registered here so the app's own manifest needs no test entry.
        val activity = ActivityInfo().apply {
            this.name = ComponentActivity::class.java.name
            packageName = app.packageName
            theme = android.R.style.Theme_DeviceDefault_NoActionBar
            exported = true
        }
        shadowOf(app.packageManager).addOrUpdateActivity(activity)
        // Endless animations (spinners) would never settle: time moves only as far as asked.
        compose.mainClock.autoAdvance = false
        ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
            this.activity = scenario
            scenario.onActivity { a ->
                a.setContent {
                    CompositionLocalProvider(LocalTimeSource provides fixedTime) {
                        Box(Modifier.fillMaxSize().background(Color(0xFF888888))) {
                            Box(Modifier.fillMaxSize().clip(CircleShape).background(Color.Black)) {
                                OrbitlyTheme(ambient = ambient, content = content)
                            }
                        }
                    }
                }
            }
            run(1_000)
            act()
            run(settleMs)
            val out = File(File(System.getProperty("orbitly.shots.dir") ?: "build/shots"), "$name.png")
            out.parentFile?.mkdirs()
            compose.onRoot().captureRoboImage(out.path, roborazziOptions = RoborazziOptions(taskType = RoborazziTaskType.Record))
            compare(name, out)
        }
    }

    /** Time in small steps with a layout pass after each: the lists place their first item over several frames. */
    private fun run(ms: Long) {
        repeat((ms / 100).toInt()) {
            compose.mainClock.advanceTimeBy(100)
            compose.waitForIdle()
        }
    }

    /** The activity the picture is drawn in, while `act` runs. */
    protected lateinit var activity: ActivityScenario<ComponentActivity>

    /** What the clock says; a test may change it in `act`. */
    protected val clock = mutableStateOf("10:09")

    private val fixedTime = object : TimeSource {
        override val currentTime: String @Composable get() = clock.value
    }

    private fun compare(name: String, shot: File) {
        val ref = System.getProperty("orbitly.shots.refs").orEmpty().ifEmpty { null }?.let { File(it, "${name.substringAfterLast('/')}.png") }?.takeIf { it.exists() } ?: return
        val a = BitmapFactory.decodeFile(ref.path)
        val b = BitmapFactory.decodeFile(shot.path)
        if (a.width != b.width || a.height != b.height) {
            println("SHOT $name: board ${a.width}x${a.height}, screen ${b.width}x${b.height}")
            return
        }
        val w = a.width
        val h = a.height
        val pa = IntArray(w * h).also { a.getPixels(it, 0, w, 0, 0, w, h) }
        val pb = IntArray(w * h).also { b.getPixels(it, 0, w, 0, 0, w, h) }
        var off = 0
        val diff = IntArray(w * h) { i ->
            val d = (0..16 step 8).maxOf { s -> abs((pa[i] shr s and 255) - (pb[i] shr s and 255)) }
            if (d > 48) off++
            0xFF000000.toInt() or (d shl 16) or (d shl 8) or d
        }
        val all = android.graphics.Bitmap.createBitmap(w * 3, h, android.graphics.Bitmap.Config.ARGB_8888)
        listOf(pa, pb, diff).forEachIndexed { n, p -> all.setPixels(p, 0, w, n * w, 0, w, h) }
        val file = File(shot.parentFile, "compare/${shot.name}")
        file.parentFile?.mkdirs()
        file.outputStream().use { all.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
        println("SHOT %s: %.2f%% of pixels differ".format(java.util.Locale.ROOT, name, 100.0 * off / (w * h)))
    }
}
