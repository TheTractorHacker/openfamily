package app.openfamily.wear.ui

import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.items
import app.openfamily.wear.R
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.CommandTracker.Slot
import app.openfamily.wear.logic.Commands
import app.openfamily.wear.logic.Format

@Composable
fun AlertsScreen(vm: WearViewModel) {
    val s by vm.snapshot.collectAsState()
    val status by vm.commands.status(Slot.Ack).collectAsState()
    DismissOnLeave(vm.commands, Slot.Ack)
    AlertsContent(s?.alerts.orEmpty(), status, ack = { vm.commands.send(Slot.Ack, Commands.Cmd.Ack, it) }, onBack = { vm.commands.dismiss(Slot.Ack) })
}

@Composable
fun AlertsContent(alerts: List<Snapshot.Alert>, status: CommandStatus, ack: (String) -> Unit, onBack: () -> Unit) {
    if (status is CommandStatus.NotSent || status is CommandStatus.NoAnswer) return FailedPage(status, onBack)
    if (alerts.isEmpty()) return EmptyPage("Alerts", R.drawable.ic_bell, "No alerts right now")
    WatchList {
        item(key = "title") { ScreenTitle("Alerts", Modifier.slot(16.dp)) }
        items(alerts, key = { it.id }) { a ->
            val kind = when (a.kind) { "sos" -> "SOS"; "help" -> "Needs help"; "check_in" -> "Check-in"; else -> "Alert" }
            val urgent = a.active && a.kind != "check_in"
            val action = when {
                !a.active -> "Ended"
                status == CommandStatus.Sending(Commands.Cmd.Ack, a.id) -> "Sending..."
                status == CommandStatus.Sent(Commands.Cmd.Ack, a.id) -> "Marked as seen"
                else -> "Tap when seen"
            }
            PillRow(
                "$kind from ${a.from}",
                Modifier.padding(bottom = 1.dp),
                detail = listOf(Format.age(now(), a.at), a.note).filter { it.isNotEmpty() }.joinToString(" · ") + "\n" + action,
                colors = if (urgent) PillColors.Sos else PillColors.Dark,
                height = 52.dp,
                corner = 17.dp,
                titleStyle = if (urgent) WatchType.RowTitle else watchText(11.sp, FontWeight.SemiBold, 1.2f),
                detailStyle = if (urgent) watchText(10.sp) else WatchType.RowDetail,
                detailLines = 4,
                onClickLabel = "mark as seen",
                onClick = if (a.active) ({ ack(a.id) }) else null,
            )
        }
    }
}
