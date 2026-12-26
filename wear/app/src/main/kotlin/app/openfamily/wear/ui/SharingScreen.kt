package app.openfamily.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openfamily.wear.R
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.CommandTracker.Slot
import app.openfamily.wear.logic.Commands
import app.openfamily.wear.logic.Presenter

@Composable
fun SharingScreen(vm: WearViewModel) {
    val s by vm.snapshot.collectAsState()
    val status by vm.commands.status(Slot.Sharing).collectAsState()
    DismissOnLeave(vm.commands, Slot.Sharing)
    SharingContent(
        s, status,
        onResume = { vm.commands.send(Slot.Sharing, Commands.Cmd.Resume) },
        onPause = { minutes -> vm.commands.send(Slot.Sharing, Commands.Cmd.Pause, minutes) },
        onBack = { vm.commands.dismiss(Slot.Sharing) },
    )
}

/** [onPause] gets the length in minutes, one of the lengths the phone accepts ("15", "60", "240"). */
@Composable
fun SharingContent(s: Snapshot?, status: CommandStatus, onResume: () -> Unit, onPause: (String) -> Unit, onBack: () -> Unit) {
    when {
        status is CommandStatus.Sending -> SendingPage()
        status is CommandStatus.NotSent || status is CommandStatus.NoAnswer -> FailedPage(status, onBack)
        s?.sharing == Snapshot.Sharing.Paused -> WatchPage {
            IconBubble(R.drawable.ic_pause, 46.dp, Modifier.at(37.dp), fill = WatchColors.AmberTint, tint = WatchColors.Amber)
            ScreenTitle(Presenter.sharingLabel(s), Modifier.at(92.dp), style = watchText(15.sp, FontWeight.Bold), sidePadding = 20.dp)
            PillButton("Resume sharing", Modifier.at(124.dp), height = 40.dp, onClick = onResume)
        }
        else -> WatchList {
            item(key = "title") { ScreenTitle(s?.let { Presenter.sharingLabel(it) } ?: "Sharing", Modifier.slot(16.dp)) }
            item(key = "15") { PillRow("Pause 15 min", icon = R.drawable.ic_pause) { onPause("15") } }
            item(key = "60") { PillRow("Pause 1 hour", icon = R.drawable.ic_pause) { onPause("60") } }
            item(key = "240") { PillRow("Pause 4 hours", icon = R.drawable.ic_pause) { onPause("240") } }
        }
    }
}
