package app.openfamily.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.wear.compose.material.Colors
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Typography

private val OrbitlyTypography = Typography(defaultFontFamily = Inter)

/** True while the watch is in ambient (low power) mode: black, no color fills, no animation. */
val LocalAmbient = compositionLocalOf { false }

@Composable
fun OrbitlyTheme(ambient: Boolean = false, content: @Composable () -> Unit) {
    val colors = Colors(
        primary = WatchColors.Lime,
        primaryVariant = Color(0xFF78B400),
        secondary = Color(0xFF38BDF8),
        background = WatchColors.Black,
        surface = WatchColors.Button,
        error = WatchColors.Sos,
        onPrimary = WatchColors.OnLime,
        onSecondary = WatchColors.OnLime,
        onBackground = WatchColors.Text,
        onSurface = WatchColors.Text,
        onSurfaceVariant = WatchColors.TextMuted,
        onError = Color.White,
    )
    CompositionLocalProvider(LocalAmbient provides ambient) {
        MaterialTheme(colors = colors, typography = OrbitlyTypography, content = content)
    }
}
