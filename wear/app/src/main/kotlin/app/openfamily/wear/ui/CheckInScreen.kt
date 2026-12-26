package app.openfamily.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.style.TextAlign
import androidx.wear.compose.material.Button
import androidx.wear.compose.material.CompactChip
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import app.openfamily.wear.CommandStatus
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.logic.Commands

@Composable
fun CheckInScreen(vm: WearViewModel) {
    val status by vm.status.collectAsState()
    var asked by remember { mutableStateOf(false) }
    CheckInContent(asked, status, onSend = { asked = true; vm.send(Commands.Cmd.CheckIn) }, onBack = { asked = false; vm.dismissStatus() })
}

@Composable
fun CheckInContent(asked: Boolean, status: CommandStatus, onSend: () -> Unit, onBack: () -> Unit) {
    ScreenList(title = "I'm OK") {
        if (!asked) {
            item { Text("Tell your circle you are fine, with where you are.", textAlign = TextAlign.Center, style = MaterialTheme.typography.body2) }
            item { Button(onClick = onSend) { Text("Send") } }
        } else {
            item { StatusBlock(status, "Sent. Your circle knows you are OK") }
            if (status !is CommandStatus.Sending) item { CompactChip(onClick = onBack, label = { Text("Back") }) }
        }
    }
}
