package app.openfamily.wear.ui

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.material.Chip
import androidx.wear.compose.material.ChipDefaults
import androidx.wear.compose.material.Text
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
    val ambient = LocalAmbient.current
    ScreenList(title = "People") {
        if (rows.isEmpty()) item { Text("No one to show yet.", textAlign = TextAlign.Center) }
        items(rows, key = { it.id }) { r ->
            Chip(
                onClick = { open(r.id) },
                modifier = Modifier.fillMaxWidth(),
                icon = { Avatar(r.initials, r.color) },
                label = { Text(r.name, maxLines = 1) },
                secondaryLabel = { Text(r.detail, maxLines = 2) },
                colors = if (ambient) ChipDefaults.outlinedChipColors() else ChipDefaults.secondaryChipColors(),
            )
        }
    }
}
