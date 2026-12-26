package app.openfamily.wear.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.ScalingLazyListState
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import app.openfamily.wear.R
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.Format
import app.openfamily.wear.logic.Presenter

@Composable
fun HomeScreen(vm: WearViewModel, go: (String) -> Unit) {
    val s by vm.snapshot.collectAsState()
    val connected by vm.phoneConnected.collectAsState()
    val restored by vm.restored.collectAsState()
    HomeContent(s, connected, restored, here = { vm.here.value }, go = go)
}

/** The home screen for the given state; no view model, so a screenshot test can draw any state. */
@Composable
fun HomeContent(
    snap: Snapshot?, connected: Boolean, restored: Boolean, here: () -> Presenter.Here?, go: (String) -> Unit,
    state: ScalingLazyListState = rememberScalingLazyListState(initialCenterItemIndex = 0),
) {
    when {
        // The stored copy is still being read (background): show nothing rather than a wrong "sign in".
        snap == null && !restored -> WatchPage {}
        snap == null || !snap.signedIn -> SignInPage()
        LocalAmbient.current -> AmbientPage(Presenter.nearest(snap, here()))
        else -> HomeList(snap, connected, go, state)
    }
}

@Composable
private fun HomeList(snap: Snapshot, connected: Boolean, go: (String) -> Unit, state: ScalingLazyListState) {
    val offline = Presenter.link(snap, connected, now()) as? Presenter.Link.Offline
    val height = if (offline != null) 36.dp else WatchSizes.RowHeight
    val bubble = if (offline != null) 24.dp else WatchSizes.Bubble
    WatchList(top = if (offline != null) 26.dp else 27.dp, bottom = if (largeText()) 33.dp else 37.dp, state = state) {
        item(key = "link") {
            if (offline == null) StatusText("Updated ${Format.age(now(), snap.ts)}", Modifier.slot(12.dp), style = WatchType.Caption, color = WatchColors.TextMuted)
            else Column {
                StatusText("Phone not connected", Modifier.slot(13.dp), style = WatchType.Time, color = WatchColors.Amber)
                StatusText("Last update ${offline.ageText}", Modifier.slot(11.dp), style = WatchType.RowDetail)
            }
        }
        item(key = "people") {
            PillRow("People", detail = "${snap.members.size} in ${snap.scope.name.ifEmpty { "your circles" }}", icon = R.drawable.ic_people, height = height, bubble = bubble) { go("people") }
        }
        item(key = "checkin") {
            PillRow("I'm OK", detail = "Tell your circle", icon = R.drawable.ic_check, colors = PillColors.Lime, height = height, bubble = bubble) { go("checkin") }
        }
        item(key = "sos") {
            PillRow("SOS", detail = "Hold to send", icon = R.drawable.ic_warning, colors = PillColors.Sos, height = height, bubble = bubble, keepAtBottom = true) { go("sos") }
        }
        item(key = "sharing") {
            val paused = snap.sharing == Snapshot.Sharing.Paused
            PillRow(
                Presenter.sharingLabel(snap), detail = if (paused) "Tap to resume" else "Tap to pause",
                icon = if (paused) R.drawable.ic_pause else R.drawable.ic_pin, iconTint = if (paused) WatchColors.Amber else WatchColors.Lime, height = 40.dp,
            ) { go("sharing") }
        }
        item(key = "chat") {
            PillRow(
                "Chat", detail = if (snap.unread > 0) "${snap.unread} new" else "Quick replies",
                icon = R.drawable.ic_chat, badge = if (snap.unread > 0) "${snap.unread}" else null, height = 40.dp,
            ) { go("chat") }
        }
        item(key = "alerts") {
            val active = snap.alerts.count { it.active }
            PillRow(
                "Alerts", detail = if (active > 0) "$active active" else "None right now",
                icon = R.drawable.ic_bell, colors = if (active > 0) PillColors.Alert else PillColors.Dark, height = 40.dp,
            ) { go("alerts") }
        }
    }
}

@Composable
private fun SignInPage() = WatchPage {
    IconBubble(R.drawable.ic_phone, 44.dp, Modifier.at(33.dp, shrinkTo = 30.dp), tint = WatchColors.Lime)
    ScreenTitle("Open Orbitly\non your phone", Modifier.at(86.dp), style = watchText(15.sp, FontWeight.Bold), sidePadding = 20.dp)
    StatusText("Sign in there and your\ncircle shows up here.", Modifier.at(131.dp))
}

/** Always-on mode: the nearest person, or the one seen last. */
@Composable
private fun AmbientPage(m: Snapshot.Member?) {
    // Reading the clock here makes the age move on with it; the phone may send nothing new for 10 minutes.
    val time = clockTime()
    // The age belongs to the status line when that has one of its own ("Left Work", "25 min ago").
    val age = (m?.lineAt ?: m?.fixAt)?.let { Format.age(now(), it) }
    WatchPage(showTime = false) {
        ClockText(time, Modifier.at(35.dp), watchText(20.sp, FontWeight.Medium))
        ScreenTitle(m?.name ?: "Nobody yet", Modifier.at(75.dp), style = watchText(26.sp, FontWeight.Bold), sidePadding = 12.dp)
        if (m != null) StatusText(Presenter.shortStatus(m), Modifier.at(112.dp), style = watchText(12.sp))
        if (age != null) StatusText(age, Modifier.at(128.dp), color = WatchColors.TextMuted)
    }
}
