package app.openfamily.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import app.openfamily.wear.R
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.CommandTracker.Slot
import app.openfamily.wear.logic.Commands

@Composable
fun CheckInScreen(vm: WearViewModel, goBack: () -> Unit) {
    val status by vm.commands.status(Slot.CheckIn).collectAsState()
    DismissOnLeave(vm.commands, Slot.CheckIn)
    CheckInContent(
        status,
        onSend = { vm.commands.send(Slot.CheckIn, Commands.Cmd.CheckIn) },
        onRetry = { vm.commands.dismiss(Slot.CheckIn) },
        onDone = goBack,
    )
}

/** [onRetry] goes back to the question after a failure, [onDone] leaves the screen after a success. */
@Composable
fun CheckInContent(status: CommandStatus, onSend: () -> Unit, onRetry: () -> Unit, onDone: () -> Unit) {
    when (status) {
        CommandStatus.Idle -> WatchPage {
            ScreenTitle("I'm OK", Modifier.at(26.dp))
            IconBubble(R.drawable.ic_check, 36.dp, Modifier.at(47.dp, shrinkTo = 28.dp), tint = WatchColors.Lime)
            StatusText("Tell your circle you are\nfine, with where you are.", Modifier.at(89.dp))
            PillButton("Send", Modifier.at(128.dp), style = WatchType.ButtonLarge, onClick = onSend)
        }
        is CommandStatus.Sending -> SendingPage()
        is CommandStatus.Sent -> WatchPage {
            IconBubble(R.drawable.ic_check, 44.dp, Modifier.at(31.dp, shrinkTo = 30.dp), fill = WatchColors.Lime, tint = WatchColors.OnLime)
            ScreenTitle("Sent", Modifier.at(82.dp), style = WatchType.Headline)
            StatusText("Your circle knows\nyou are OK", Modifier.at(104.dp))
            PillButton("Back", Modifier.at(137.dp), colors = PillColors.Button, height = 32.dp, onClick = onDone)
        }
        else -> FailedPage(status, onRetry)
    }
}
