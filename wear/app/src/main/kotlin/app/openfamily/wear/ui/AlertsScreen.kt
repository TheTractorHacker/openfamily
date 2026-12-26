package app.openfamily.wear.ui

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.material.Chip
import androidx.wear.compose.material.ChipDefaults
import androidx.wear.compose.material.Text
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.Commands
import app.openfamily.wear.logic.Format
import app.openfamily.wear.logic.Sos

@Composable
fun AlertsScreen(vm: WearViewModel) {
    val s by vm.snapshot.collectAsState()
    AlertsContent(s?.alerts.orEmpty()) { id -> vm.send(Commands.Cmd.Ack, id) }
}

@Composable
fun AlertsContent(alerts: List<Snapshot.Alert>, ack: (String) -> Unit) {
    ScreenList(title = "Alerts") {
        if (alerts.isEmpty()) item { Text("No alerts right now.", textAlign = TextAlign.Center) }
        items(alerts, key = { it.id }) { a ->
            val kind = when (a.kind) { "sos" -> "SOS"; "help" -> "Needs help"; "check_in" -> "Check-in"; else -> "Alert" }
            Chip(
                onClick = { ack(a.id) },
                modifier = Modifier.fillMaxWidth(),
                label = { Text("$kind from ${a.from}", maxLines = 2) },
                secondaryLabel = { Text(listOf(Format.age(now(), a.at), a.note, if (a.active) "Tap = seen" else "ended").filter { it.isNotEmpty() }.joinToString(" · "), maxLines = 3) },
                colors = if (a.active && a.kind != "check_in") ChipDefaults.chipColors(backgroundColor = Brand.Sos.copy(alpha = 0.35f)) else ChipDefaults.secondaryChipColors(),
            )
        }
    }
}
