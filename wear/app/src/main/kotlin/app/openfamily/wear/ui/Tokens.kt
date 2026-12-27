package app.openfamily.wear.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import app.openfamily.wear.R

// Design tokens of the approved watch mockups. The boards are 396 px for a 198 dp watch, so every
// size here is the board's px value divided by two (24 px text = 12 sp, 76 px row = 38 dp).

/** Inter, bundled (SIL Open Font License, assets/licenses/Inter-OFL.txt). */
val Inter = FontFamily(
    Font(R.font.inter_regular, FontWeight.Normal),
    Font(R.font.inter_medium, FontWeight.Medium),
    Font(R.font.inter_semibold, FontWeight.SemiBold),
    Font(R.font.inter_bold, FontWeight.Bold),
)

object WatchColors {
    val Black = Color(0xFF000000)
    /** Titles and row names. */
    val Text = Color(0xFFFAFAFA)
    /** The clock and running text. */
    val TextSoft = Color(0xFFD4D4D4)
    /** Second lines and ages. */
    val TextMuted = Color(0xFFA3A3A3)

    val Lime = Color(0xFFA3E635)
    val OnLime = Color(0xFF0A0A0A)
    val OnLimeDetail = Color(0xFF1F2D05)
    val LimeBubble = Color(0xFF0A0A0A).copy(alpha = 0.14f)

    val Row = Color(0xFF171717)
    val RowBorder = Color(0xFFFAFAFA).copy(alpha = 0.10f)
    val Bubble = Color(0xFF2A2A2D)
    val Button = Color(0xFF222224)
    val ButtonBorder = Color(0xFFFAFAFA).copy(alpha = 0.12f)

    val Sos = Color(0xFFDC2626)
    val OnSos = Color(0xFFFFFFFF)
    val SosBubble = Color(0xFFFFFFFF).copy(alpha = 0.18f)
    /** Ring around the round SOS and countdown buttons. */
    val SosHalo = Sos.copy(alpha = 0.22f)
    /** Unfilled part of the hold ring. */
    val SosTrack = Color(0xFFFFFFFF).copy(alpha = 0.25f)
    val SosTint = Sos.copy(alpha = 0.18f)
    val SosIcon = Color(0xFFFCA5A5)
    /** Text that says emergency services are not called. */
    val SosText = Color(0xFFFECACA)

    val AlertRow = Color(0xFF2A1111)
    val AlertBorder = Color(0xFFF87171).copy(alpha = 0.40f)
    val AlertBubble = Color(0xFFF87171).copy(alpha = 0.18f)

    val Amber = Color(0xFFFBBF24)
    val AmberText = Color(0xFFFDE68A)
    val AmberTint = Color(0xFF251D0C)

    /** Fill of the direction dial. */
    val Dial = Color(0xFF0F0F10)
}

object WatchSizes {
    /** Where the clock starts, from the top of the screen. */
    val TimeTop = 12.dp
    /** Smallest gap between a row and the side of the screen. */
    val SideMargin = 16.dp
    /** Smallest gap between a row's rounded corner and the round edge. */
    val RimMargin = 5.dp
    val RowHeight = 38.dp
    val RowGap = 4.dp
    val Bubble = 26.dp
}

/**
 * Text style of the mockups: Inter, no extra letter spacing, and the CSS line height ([lineHeight] times the size,
 * the spare room split evenly above and below). [size] is the board's px value divided by two.
 */
fun watchText(size: TextUnit, weight: FontWeight = FontWeight.Normal, lineHeight: Float = 1.25f): TextStyle = TextStyle(
    fontFamily = Inter,
    fontSize = size,
    fontWeight = weight,
    letterSpacing = 0.sp,
    lineHeight = lineHeight.em,
    lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None),
)

/** The text styles the boards repeat. For a size used once, call [watchText]. */
object WatchType {
    val Time = watchText(10.sp, FontWeight.SemiBold)
    /** Screen title under the clock. */
    val Title = watchText(13.sp, FontWeight.Bold)
    val RowTitle = watchText(12.sp, FontWeight.SemiBold, 1.2f)
    val RowDetail = watchText(9.sp)
    /** "Updated just now" under the clock. */
    val Caption = watchText(9.sp, FontWeight.Medium)
    /** Running text on message pages. */
    val Body = watchText(11.sp)
    /** "Sent", "Not sent". */
    val Headline = watchText(17.sp, FontWeight.Bold)
    /** "No alerts right now". */
    val Empty = watchText(12.sp, FontWeight.SemiBold)
    val Button = watchText(12.sp, FontWeight.Bold)
    val ButtonLarge = watchText(14.sp, FontWeight.Bold)
}
