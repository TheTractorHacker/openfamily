package app.openfamily.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import app.openfamily.wear.CommandStatus
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.logic.Commands
import app.openfamily.wear.logic.QuickReplies

@Composable
fun ChatScreen(vm: WearViewModel) {
    val s by vm.snapshot.collectAsState()
    val status by vm.status.collectAsState()
    var asked by remember { mutableStateOf(false) }
    ChatContent(s?.unread ?: 0, asked, status) { id -> asked = true; vm.send(Commands.Cmd.Reply, id) }
}

@Composable
fun ChatContent(unread: Int, asked: Boolean, status: CommandStatus, reply: (String) -> Unit) {
    ScreenList(title = "Quick reply") {
        if (unread > 0) item { Text("$unread unread on your phone", color = Brand.Lime, style = MaterialTheme.typography.caption1) }
        if (asked && status !is CommandStatus.Idle) item { StatusBlock(status, "Sent") }
        items(QuickReplies.all, key = { it.id }) { r ->
            MenuChip(r.label, null) { reply(r.id) }
        }
    }
}
