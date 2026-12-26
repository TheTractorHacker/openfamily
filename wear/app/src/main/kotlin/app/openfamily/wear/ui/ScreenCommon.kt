package app.openfamily.wear.ui

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.wear.compose.material.Chip
import androidx.wear.compose.material.ChipDefaults
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import app.openfamily.wear.logic.Sos
import java.util.Locale

internal fun now() = System.currentTimeMillis()

@Composable
internal fun MenuChip(label: String, secondary: String? = null, badge: String? = null, danger: Boolean = false, onClick: () -> Unit) {
    val ambient = LocalAmbient.current
    Chip(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth(),
        label = { Text(label, maxLines = 2) },
        secondaryLabel = secondary?.let { { Text(it, maxLines = 2) } },
        icon = badge?.let { { Text(it, color = if (danger) Brand.Sos else Brand.Lime, style = MaterialTheme.typography.title3) } },
        colors = if (ambient) ChipDefaults.outlinedChipColors()
        else if (danger) ChipDefaults.chipColors(backgroundColor = Brand.Sos.copy(alpha = 0.35f))
        else ChipDefaults.secondaryChipColors(),
    )
}

@Composable
fun isMetric(): Boolean = remember { Locale.getDefault().country !in setOf("US", "GB", "LR", "MM") }
