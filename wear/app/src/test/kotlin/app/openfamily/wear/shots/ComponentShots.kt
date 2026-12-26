package app.openfamily.wear.shots

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.ScalingLazyListState
import app.openfamily.wear.R
import app.openfamily.wear.ui.IconBubble
import app.openfamily.wear.ui.InitialsBubble
import app.openfamily.wear.ui.PillButton
import app.openfamily.wear.ui.PillColors
import app.openfamily.wear.ui.PillRow
import app.openfamily.wear.ui.RoundButton
import app.openfamily.wear.ui.ScreenTitle
import app.openfamily.wear.ui.StatusText
import app.openfamily.wear.ui.WatchColors
import app.openfamily.wear.ui.WatchList
import app.openfamily.wear.ui.WatchPage
import app.openfamily.wear.ui.WatchType
import app.openfamily.wear.ui.slot
import app.openfamily.wear.ui.watchText
import kotlinx.coroutines.runBlocking
import org.junit.Test

/** The shared components, arranged like the boards that use them (`components/<board>.png`), to check them against the mockups. */
class ComponentShots : WatchShots() {
    @Composable
    private fun Home(state: ScalingLazyListState = ScalingLazyListState(0)) = WatchList(top = 27.dp, state = state) {
        item { StatusText("Updated just now", style = WatchType.Caption, color = WatchColors.TextMuted, modifier = Modifier.slot(12.dp)) }
        item { PillRow("People", detail = "3 in Family", icon = R.drawable.ic_people) {} }
        item { PillRow("I'm OK", detail = "Tell your circle", icon = R.drawable.ic_check, colors = PillColors.Lime) {} }
        item { PillRow("SOS", detail = "Hold to send", icon = R.drawable.ic_warning, colors = PillColors.Sos) {} }
        item { PillRow("Sharing on", detail = "Tap to pause", icon = R.drawable.ic_pin, iconTint = WatchColors.Lime, height = 40.dp) {} }
        item { PillRow("Chat", detail = "2 new", icon = R.drawable.ic_chat, badge = "2", height = 40.dp) {} }
        item { PillRow("Alerts", detail = "1 active", icon = R.drawable.ic_bell, colors = PillColors.Alert, height = 40.dp) {} }
    }

    @Test fun home() = shot("components/WearHome") { Home() }

    @Test
    fun homeEnd() {
        val state = ScalingLazyListState(0)
        shot("components/WearHome2", act = { compose.runOnUiThread { runBlocking { state.dispatchRawDelta(2_000f) } } }) { Home(state) }
    }

    @Test fun homeAmbient() = shot("components/WearHome-ambient", ambient = true) { Home() }
    @Test fun homeSmall() = shot("components/WearHome-192", watch = Watch.Small) { Home() }
    @Test fun homeLarge() = shot("components/WearHome-227", watch = Watch.Large) { Home() }
    @Test fun homeBigText() = shot("components/WearHome-text130", fontScale = 1.3f) { Home() }

    @Test
    fun people() = shot("components/WearPeople") {
        WatchList {
            item { ScreenTitle("People", Modifier.slot(16.dp)) }
            item { PillRow("Alex (you)", detail = "At Home · 86%", leading = { InitialsBubble("A", 0xFFA3E635.toInt()) }) {} }
            item { PillRow("Sam", detail = "At Work · 54%", leading = { InitialsBubble("S", 0xFF7DD3FC.toInt()) }) {} }
            item { PillRow("Jordan", detail = "Driving 30 mph · 71%", leading = { InitialsBubble("J", 0xFFF9A8D4.toInt()) }) {} }
        }
    }

    @Composable
    private fun NotSent() = WatchPage {
        IconBubble(R.drawable.ic_phone_off, 44.dp, Modifier.at(31.dp), fill = WatchColors.AmberTint, tint = WatchColors.Amber)
        ScreenTitle("Not sent", Modifier.at(82.dp), style = WatchType.Headline)
        StatusText("The phone is\nnot connected.", Modifier.at(104.dp))
        PillButton("Back", Modifier.at(137.dp), colors = PillColors.Button, height = 32.dp) {}
    }

    @Test fun notSent() = shot("components/WearNotSent") { NotSent() }
    @Test fun notSentSmall() = shot("components/WearNotSent-192", watch = Watch.Small) { NotSent() }
    @Test fun notSentLarge() = shot("components/WearNotSent-227", watch = Watch.Large) { NotSent() }
    @Test fun notSentBigText() = shot("components/WearNotSent-text130", fontScale = 1.3f) { NotSent() }

    @Test
    fun sos() = shot("components/WearSos") {
        WatchPage {
            RoundButton("SOS", "Hold to send SOS", Modifier.at(34.dp))
            ScreenTitle("Hold to alert your circle", Modifier.at(102.dp), style = watchText(12.sp, FontWeight.Bold), sidePadding = 20.dp)
            StatusText(
                buildAnnotatedString {
                    append("Does ")
                    withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append("not") }
                    append(" call\nemergency services")
                },
                Modifier.at(118.dp),
                style = watchText(11.sp, FontWeight.Medium), color = WatchColors.SosText,
            )
            StatusText("5 seconds to cancel", Modifier.at(148.dp), style = watchText(10.sp))
        }
    }
}
