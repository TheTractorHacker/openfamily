package app.openfamily.wear.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material.CompactChip
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import androidx.wear.remote.interactions.RemoteActivityHelper
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.Format
import app.openfamily.wear.logic.Geo
import app.openfamily.wear.logic.Presenter
import java.util.concurrent.Executors

private val remoteExecutor by lazy { Executors.newSingleThreadExecutor() }

@Composable
fun PersonScreen(vm: WearViewModel, id: String, openCompass: () -> Unit) {
    val s by vm.snapshot.collectAsState()
    val here by vm.here.collectAsState()
    val ctx = LocalContext.current
    PersonContent(
        s, id, here, openCompass,
        openOnPhone = { m ->
            // The watch has no map: ask the paired phone to show the place in its map app.
            val geo = Uri.parse("geo:${m.lat},${m.lon}?q=${m.lat},${m.lon}(${Uri.encode(m.name)})")
            val intent = Intent(Intent.ACTION_VIEW).addCategory(Intent.CATEGORY_BROWSABLE).setData(geo)
            runCatching { RemoteActivityHelper(ctx, remoteExecutor).startRemoteActivity(intent, null) }
        },
    )
}

@Composable
fun PersonContent(s: Snapshot?, id: String, here: Presenter.Here?, openCompass: () -> Unit, openOnPhone: (Snapshot.Member) -> Unit) {
    val m = s?.members?.firstOrNull { it.id == id }
    ScreenList {
        if (m == null) {
            item { Text("This person is no longer in the list.", textAlign = TextAlign.Center) }
            return@ScreenList
        }
        item { Avatar(m.initials, m.color, 44.dp) }
        item { Text(m.name, style = MaterialTheme.typography.title2, textAlign = TextAlign.Center) }
        item { Text(Presenter.subtitle(m, now()), textAlign = TextAlign.Center) }
        if (m.address.isNotEmpty() && !(m.state == Snapshot.State.AtPlace && m.address == m.place)) {
            item { Text(m.address, style = MaterialTheme.typography.body2, textAlign = TextAlign.Center) }
        }
        item {
            val parts = buildList {
                add("Seen ${Format.age(now(), m.fixAt ?: s.ts)}")
                if (m.battery >= 0) add("Battery ${m.battery}%")
            }
            Text(parts.joinToString(" · "), style = MaterialTheme.typography.caption1, color = MaterialTheme.colors.onSurfaceVariant, textAlign = TextAlign.Center)
        }
        val d = here?.let { Presenter.distanceTo(m, it) }
        if (m.hasPosition && !m.isYou) {
            item {
                MenuChip("Direction", d?.let { Geo.formatDistance(it, metric = isMetric()) } ?: "Distance and bearing", "↗") { openCompass() }
            }
        }
        if (m.hasPosition) {
            item {
                CompactChip(
                    onClick = { openOnPhone(m) },
                    label = { Text("Open on phone") },
                )
            }
        }
    }
}
