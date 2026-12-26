package app.openfamily.wear.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.ScalingLazyListState
import androidx.wear.compose.foundation.lazy.itemsIndexed
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.CommandTracker.Slot
import app.openfamily.wear.logic.Commands
import app.openfamily.wear.logic.QuickReplies

@Composable
fun ChatScreen(vm: WearViewModel) {
    val s by vm.snapshot.collectAsState()
    val status by vm.commands.status(Slot.Reply).collectAsState()
    DismissOnLeave(vm.commands, Slot.Reply)
    ChatContent(s?.unread ?: 0, status, reply = { vm.commands.send(Slot.Reply, Commands.Cmd.Reply, it) }, onBack = { vm.commands.dismiss(Slot.Reply) })
}

@Composable
fun ChatContent(
    unread: Int, status: CommandStatus, reply: (String) -> Unit, onBack: () -> Unit,
    state: ScalingLazyListState = rememberScalingLazyListState(initialCenterItemIndex = 0),
) {
    if (status is CommandStatus.NotSent || status is CommandStatus.NoAnswer) return FailedPage(status, onBack)
    // "Sent" is at the top; the reply may have been picked further down.
    LaunchedEffect(status) { if (status != CommandStatus.Idle) state.animateScrollToItem(0) }
    // The first three share the resting screen with the title and its line; the boards give the others, and the third once
    // the list has moved, a roomier height.
    val moved by remember(state) { derivedStateOf { state.canScrollBackward } }
    WatchList(bottom = 42.dp, state = state) {
        item(key = "title") {
            Column {
                ScreenTitle("Quick reply", Modifier.slot(if (status == CommandStatus.Idle && unread == 0) 16.dp else 17.dp))
                val line = watchText(12.sp, FontWeight.Bold)
                when {
                    status is CommandStatus.Sending -> StatusText("Sending...", Modifier.slot(14.dp), style = line)
                    status is CommandStatus.Sent -> StatusText("Sent", Modifier.slot(14.dp), style = line, color = WatchColors.Lime)
                    unread > 0 -> StatusText("$unread unread on your phone", Modifier.slot(11.dp), style = watchText(9.sp, FontWeight.SemiBold), color = WatchColors.Lime)
                }
            }
        }
        itemsIndexed(QuickReplies.all, key = { _, r -> r.id }) { i, r -> PillRow(r.label, height = if (i < 2 || i == 2 && !moved) 33.dp else 37.dp) { reply(r.id) } }
    }
}
