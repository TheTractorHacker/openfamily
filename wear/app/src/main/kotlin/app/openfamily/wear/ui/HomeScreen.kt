package app.openfamily.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.text.style.TextAlign
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.data.Snapshot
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
fun HomeContent(snap: Snapshot?, connected: Boolean, restored: Boolean, here: () -> Presenter.Here?, go: (String) -> Unit) {
    val ambient = LocalAmbient.current
    ScreenList {
        // The stored copy is still being read (background): show nothing rather than a wrong "sign in".
        if (snap == null && !restored) return@ScreenList
        item(key = "link") { LinkBanner(snap, connected, now()) }
        if (snap == null || !snap.signedIn) {
            item(key = "signin") { Text("Sign in on your phone, then open Orbitly there.", textAlign = TextAlign.Center, style = MaterialTheme.typography.body2) }
            return@ScreenList
        }
        if (ambient) {
            val nearest = Presenter.nearest(snap, here())
            item(key = "ambient") {
                Text(nearest?.name ?: "Nobody yet", style = MaterialTheme.typography.title2, textAlign = TextAlign.Center)
                if (nearest != null) Text(Presenter.subtitle(nearest, now()), textAlign = TextAlign.Center, style = MaterialTheme.typography.body2)
            }
            return@ScreenList
        }
        item(key = "people") { MenuChip("People", "${snap.members.size} in ${snap.scope.name.ifEmpty { "your circles" }}", "●") { go("people") } }
        item(key = "checkin") { MenuChip("I'm OK", "Tell your circle", "✓") { go("checkin") } }
        item(key = "sos") { MenuChip("SOS", "Hold to send", "!", danger = true) { go("sos") } }
        item(key = "sharing") { MenuChip(Presenter.sharingLabel(snap), if (snap.sharing == Snapshot.Sharing.Paused) "Tap to resume" else "Tap to pause", "◉") { go("sharing") } }
        item(key = "chat") { MenuChip("Chat", if (snap.unread > 0) "${snap.unread} new" else "Quick replies", if (snap.unread > 0) "${snap.unread}" else "✉") { go("chat") } }
        val active = snap.alerts.count { it.active }
        item(key = "alerts") { MenuChip("Alerts", if (active > 0) "$active active" else "None right now", if (active > 0) "$active" else "△", danger = active > 0) { go("alerts") } }
    }
}
