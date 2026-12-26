package app.openfamily.wear.shots

import app.openfamily.wear.ui.HomeContent
import org.junit.Test

/** The screens as they are in the app today, in the state of the board with the same name. */
class CurrentScreensShots : WatchShots() {
    @Test
    fun home() = shot("WearHome") { HomeContent(ShotData.snapshot(), connected = true, restored = true, here = { null }, go = {}) }
}
