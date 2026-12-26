package app.openfamily.wear.shots

import android.app.Application
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import app.openfamily.wear.ui.openOnPhone
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowToast

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class OpenOnPhoneTest {
    /** There is no phone here, so it cannot be opened; the tap must not go unanswered. */
    @Test fun saysSoWhenThePhoneCannotBeReached() {
        openOnPhone(ApplicationProvider.getApplicationContext(), ShotData.sam)
        val until = System.currentTimeMillis() + 10_000
        while (ShadowToast.shownToastCount() == 0 && System.currentTimeMillis() < until) {
            Thread.sleep(20)
            shadowOf(Looper.getMainLooper()).idle()
        }
        assertEquals("Could not open it on the phone", ShadowToast.getTextOfLatestToast())
    }
}
