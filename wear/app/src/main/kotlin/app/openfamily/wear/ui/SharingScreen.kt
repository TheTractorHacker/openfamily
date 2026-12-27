package app.openfamily.wear.ui

import androidx.compose.foundation.layout.Column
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
        // Resumed, and still paused: a resume ends a pause, it does not switch sharing on in the phone app.
        s?.sharing == Snapshot.Sharing.Paused && status == CommandStatus.Sent(Commands.Cmd.Resume) -> WatchPage {
            val timed = s.pausedUntil != null
            IconBubble(R.drawable.ic_pause, 44.dp, Modifier.at(31.dp, shrinkTo = 30.dp), fill = WatchColors.AmberTint, tint = WatchColors.Amber)
            ScreenTitle(if (timed) "Sent" else "Sharing is off", Modifier.at(82.dp), style = WatchType.Headline, sidePadding = 12.dp)
            StatusText(if (timed) "Your phone still says\npaused." else "Turn it on in Orbitly\non your phone.", Modifier.at(104.dp))
            PillButton("Back", Modifier.at(137.dp), colors = PillColors.Button, height = 32.dp, onClick = onBack)
        }
        s?.sharing == Snapshot.Sharing.Paused -> WatchPage {
            IconBubble(R.drawable.ic_pause, 46.dp, Modifier.at(37.dp, shrinkTo = 30.dp), fill = WatchColors.AmberTint, tint = WatchColors.Amber)
            ScreenTitle(Presenter.sharingLabel(s), Modifier.at(92.dp), style = watchText(15.sp, FontWeight.Bold), sidePadding = 20.dp)
            PillButton("Resume sharing", Modifier.at(124.dp), height = 40.dp, onClick = onResume)
        }
        // With large text the last row needs a place further up to be wide enough for its words.
        else -> WatchList(bottom = if (largeText()) 45.dp else 37.dp) {
            item(key = "title") {
                Column {
                    ScreenTitle(s?.let { Presenter.sharingLabel(it) } ?: "Sharing", Modifier.slot(16.dp))
                    // The phone said yes, but its data does not show the pause yet.
                    if (status is CommandStatus.Sent && status.cmd == Commands.Cmd.Pause) {
                        StatusText("Sent", Modifier.slot(14.dp), style = watchText(12.sp, FontWeight.Bold), color = WatchColors.Lime)
                    }
                }
            }
            item(key = "15") { PillRow("Pause 15 min", icon = R.drawable.ic_pause) { onPause("15") } }
            item(key = "60") { PillRow("Pause 1 hour", icon = R.drawable.ic_pause) { onPause("60") } }
            item(key = "240") { PillRow("Pause 4 hours", icon = R.drawable.ic_pause) { onPause("240") } }
        }
    }
}
