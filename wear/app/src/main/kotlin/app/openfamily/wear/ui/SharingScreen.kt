package app.openfamily.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import app.openfamily.wear.CommandStatus
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.Commands
import app.openfamily.wear.logic.Presenter

@Composable
fun SharingScreen(vm: WearViewModel) {
    val s by vm.snapshot.collectAsState()
    val status by vm.status.collectAsState()
    var asked by remember { mutableStateOf(false) }
    SharingContent(
        s, asked, status,
        onResume = { asked = true; vm.send(Commands.Cmd.Resume) },
        onPause = { minutes -> asked = true; vm.send(Commands.Cmd.Pause, minutes) },
    )
}

/** [onPause] gets the length in minutes, one of the lengths the phone accepts ("15", "60", "240"). */
@Composable
fun SharingContent(s: Snapshot?, asked: Boolean, status: CommandStatus, onResume: () -> Unit, onPause: (String) -> Unit) {
    val paused = s?.sharing == Snapshot.Sharing.Paused
    ScreenList(title = s?.let { Presenter.sharingLabel(it) } ?: "Sharing") {
        if (asked && status !is CommandStatus.Idle) item { StatusBlock(status, if (paused) "Sharing is paused" else "Sharing is on") }
        if (paused) {
            item { MenuChip("Resume sharing", null) { onResume() } }
        } else {
            item { MenuChip("Pause 15 min", null) { onPause("15") } }
            item { MenuChip("Pause 1 hour", null) { onPause("60") } }
            item { MenuChip("Pause 4 hours", null) { onPause("240") } }
        }
    }
}
