package app.openfamily.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.wear.compose.foundation.lazy.items
import app.openfamily.wear.R
import app.openfamily.wear.WearViewModel
import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.Presenter

@Composable
fun PeopleScreen(vm: WearViewModel, open: (String) -> Unit) {
    val s by vm.snapshot.collectAsState()
    val here by vm.here.collectAsState()
    PeopleContent(s, here, open)
}

@Composable
fun PeopleContent(s: Snapshot?, here: Presenter.Here?, open: (String) -> Unit) {
    val rows = remember(s, here) { s?.let { Presenter.rows(it, now(), here) }.orEmpty() }
    if (rows.isEmpty()) return EmptyPage("People", R.drawable.ic_people, "No one to show yet")
    // With large text the last row needs a place further up to be wide enough for its words.
    WatchList(bottom = if (largeText()) 45.dp else 37.dp) {
        item(key = "title") { ScreenTitle("People", Modifier.slot(16.dp)) }
        items(rows, key = { it.id }) { r ->
            PillRow(r.name, detail = r.detail, detailShort = r.subtitle, leading = { InitialsBubble(r.initials, r.color) }) { open(r.id) }
        }
    }
}
