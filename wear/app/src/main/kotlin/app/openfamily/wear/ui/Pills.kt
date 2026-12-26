package app.openfamily.wear.ui

import androidx.annotation.DrawableRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.material.Icon
import androidx.wear.compose.material.Text

/** Colors of a [PillRow] or [PillButton]. In ambient mode every pill is black with an outline. */
@Immutable
data class PillColors(
    val fill: Color,
    val title: Color,
    val detail: Color,
    val bubble: Color,
    val icon: Color,
    val border: Color? = null,
) {
    companion object {
        val Dark = PillColors(WatchColors.Row, WatchColors.Text, WatchColors.TextMuted, WatchColors.Bubble, WatchColors.Text, WatchColors.RowBorder)
        val Lime = PillColors(WatchColors.Lime, WatchColors.OnLime, WatchColors.OnLimeDetail, WatchColors.LimeBubble, WatchColors.OnLime)
        val Sos = PillColors(WatchColors.Sos, WatchColors.OnSos, WatchColors.OnSos, WatchColors.SosBubble, WatchColors.OnSos)
        /** There is an active alert. */
        val Alert = PillColors(WatchColors.AlertRow, WatchColors.SosText, WatchColors.SosText, WatchColors.AlertBubble, WatchColors.SosText, WatchColors.AlertBorder)
        /** Second-choice button: "Back", "Done", "Open on phone". */
        val Button = PillColors(WatchColors.Button, WatchColors.Text, WatchColors.TextMuted, WatchColors.Bubble, WatchColors.Text, WatchColors.ButtonBorder)

        private val Ambient = PillColors(WatchColors.Black, WatchColors.TextSoft, WatchColors.TextMuted, WatchColors.Black, WatchColors.TextSoft, WatchColors.TextMuted)
    }

    internal fun shown(ambient: Boolean) = if (ambient) Ambient else this
}

/**
 * The rounded row of the lists: a leading [icon] in a circle (or [leading], e.g. an [InitialsBubble]), a [title] with
 * an optional [detail] line, and an optional [badge] count at the end. Its width follows the round screen ([roundRow]).
 *
 * [detailShort] stands in for [detail] while the row is too narrow for it near the edge.
 *
 * [height] is a minimum: larger system text makes the row taller. A row without [onClick] is not a button.
 * [onClickLabel] completes the screen reader's "double tap to ...". [keepAtBottom]: always at full strength at the bottom.
 */
@Composable
fun PillRow(
    title: String,
    modifier: Modifier = Modifier,
    detail: String? = null,
    detailShort: String? = null,
    colors: PillColors = PillColors.Dark,
    @DrawableRes icon: Int? = null,
    iconTint: Color? = null,
    leading: (@Composable () -> Unit)? = null,
    badge: String? = null,
    height: Dp = WatchSizes.RowHeight,
    corner: Dp = height / 2,
    bubble: Dp = WatchSizes.Bubble,
    titleStyle: TextStyle = WatchType.RowTitle,
    detailStyle: TextStyle = WatchType.RowDetail,
    detailLines: Int = 2,
    keepAtBottom: Boolean = false,
    onClickLabel: String? = null,
    onClick: (() -> Unit)? = null,
) {
    val ambient = LocalAmbient.current
    val c = colors.shown(ambient)
    // The boards draw the outline outside the padding, so outlined rows sit half a dp further in.
    val edge = if (colors.border != null) 0.5.dp else 0.dp
    val fit = remember { RowFit() }
    Row(
        modifier = modifier.pill(c, corner, height, onClickLabel, onClick, fit, keepAtBottom)
            .padding(start = edge + if (icon != null || leading != null) 7.dp else 12.dp, end = edge + if (badge != null) 10.dp else 6.dp, top = 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (leading != null) leading()
        else if (icon != null) {
            // 28 px icon in the 52 px circle, 25 px in the 48 px one.
            IconBubble(icon, size = bubble, iconSize = if (bubble < 26.dp) 12.5.dp else 14.dp, fill = c.bubble, tint = if (ambient) c.icon else iconTint ?: c.icon)
        }
        val short = detailShort?.takeIf { !detail.isNullOrEmpty() && it.isNotEmpty() && it != detail }
        RowTexts(fit, Modifier.weight(1f), hasShort = short != null) {
            Text(title, style = titleStyle, color = c.title, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (!detail.isNullOrEmpty()) Text(detail, style = detailStyle, color = c.detail, maxLines = detailLines, overflow = TextOverflow.Ellipsis)
            // A screen reader still gets all of it.
            if (short != null) Text(short, Modifier.clearAndSetSemantics { this.text = AnnotatedString(detail.orEmpty()) }, style = detailStyle, color = c.detail, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (badge != null) CountBadge(badge)
    }
}

/** A wide button with a centered label and an optional icon before it. */
@Composable
fun PillButton(
    text: String,
    modifier: Modifier = Modifier,
    colors: PillColors = PillColors.Lime,
    @DrawableRes icon: Int? = null,
    height: Dp = WatchSizes.RowHeight,
    style: TextStyle = WatchType.Button,
    onClickLabel: String? = null,
    onClick: () -> Unit,
) {
    val c = colors.shown(LocalAmbient.current)
    val fit = remember { RowFit() }
    val need = remember(height, icon != null) { NeedsRoom(ButtonNeed(height / 2, if (icon != null) 35.dp else 16.dp, fit)) }
    Row(
        modifier = modifier.then(need).pill(c, height / 2, height, onClickLabel, onClick, fit).padding(horizontal = 6.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp, Alignment.CenterHorizontally),
    ) {
        if (icon != null) Icon(painterResource(icon), contentDescription = null, modifier = Modifier.size(14.dp), tint = c.title)
        RowTexts(fit, Modifier.weight(1f, fill = false)) {
            Text(text, style = style, color = c.title, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun Modifier.pill(c: PillColors, corner: Dp, height: Dp, onClickLabel: String?, onClick: (() -> Unit)?, fit: RowFit, keepAtBottom: Boolean = false): Modifier {
    val shape = RoundedCornerShape(corner)
    var m = this.roundRow(corner, fit, keepAtBottom).fillMaxWidth().heightIn(min = height).clip(shape).background(c.fill)
    if (c.border != null) m = m.border(BorderStroke(0.5.dp, c.border), shape)
    return if (onClick == null) m.semantics(mergeDescendants = true) {}
    else m.clickable(onClickLabel = onClickLabel, role = Role.Button, onClick = onClick)
}

/** A stroke icon in a filled circle. Decoration unless [contentDescription] is given. */
@Composable
fun IconBubble(
    @DrawableRes icon: Int,
    size: Dp,
    modifier: Modifier = Modifier,
    iconSize: Dp = size * 0.53f,
    fill: Color = WatchColors.Row,
    tint: Color = WatchColors.TextMuted,
    contentDescription: String? = null,
) {
    val ambient = LocalAmbient.current
    Box(modifier.size(size).background(if (ambient) WatchColors.Black else fill, CircleShape), contentAlignment = Alignment.Center) {
        Icon(painterResource(icon), contentDescription = contentDescription, modifier = Modifier.size(iconSize), tint = if (ambient) WatchColors.TextSoft else tint)
    }
}

/** Black or white, whichever reads better on a person's color. */
internal fun inkOn(fill: Color): Color = if (fill.luminance() > 0.18f) WatchColors.OnLime else Color.White

/** A person's initials on their color. The letters are black or white, whichever reads better on it. */
@Composable
fun InitialsBubble(initials: String, color: Int, modifier: Modifier = Modifier, size: Dp = WatchSizes.Bubble) {
    val ambient = LocalAmbient.current
    val fill = Color(color)
    val base = modifier.size(size).clip(CircleShape)
    Box(
        // The name is next to it: nothing extra for the screen reader.
        (if (ambient) base.border(1.dp, WatchColors.TextMuted, CircleShape) else base.background(fill)).clearAndSetSemantics {},
        contentAlignment = Alignment.Center,
    ) {
        // Sized with the circle, not with the system text, so two letters always fit.
        val font = with(LocalDensity.current) { (size * if (initials.length > 1) 0.38f else 0.44f).toSp() }
        Text(
            initials.take(2),
            style = watchText(font, FontWeight.Bold),
            color = if (ambient) WatchColors.TextSoft else inkOn(fill),
            maxLines = 1,
            softWrap = false,
        )
    }
}

@Composable
private fun CountBadge(text: String) {
    val ambient = LocalAmbient.current
    Box(
        Modifier.defaultMinSize(minWidth = 17.dp, minHeight = 17.dp)
            .background(if (ambient) WatchColors.Black else WatchColors.Lime, CircleShape)
            .padding(horizontal = 5.dp)
            // The detail line already says "2 new".
            .clearAndSetSemantics {},
        contentAlignment = Alignment.Center,
    ) {
        Text(text, style = watchText(10.sp, FontWeight.Bold), color = if (ambient) WatchColors.TextSoft else WatchColors.OnLime, maxLines = 1)
    }
}

private fun Modifier.haloBehind(width: Dp) = drawBehind { drawCircle(WatchColors.SosHalo, radius = size.minDimension / 2 + width.toPx()) }

/**
 * The round red button (SOS, the countdown number): white rim and a soft halo around it. [size] is the button without
 * the halo, which is drawn [halo] wide outside it and takes no room in the layout. Give a [contentDescription] that
 * says what it does or means. The letters keep their size ([textSize]) with large system text. Gestures other than a tap go in [gesture],
 * which sits inside the circle. [live]: screen readers say it again when it changes.
 */
@Composable
fun RoundButton(
    text: String,
    contentDescription: String,
    modifier: Modifier = Modifier,
    size: Dp = 60.dp,
    textSize: Dp = 20.dp,
    halo: Dp = 6.dp,
    gesture: Modifier = Modifier,
    live: Boolean = false,
    onClick: (() -> Unit)? = null,
) {
    val ambient = LocalAmbient.current
    var m = modifier.size(size)
    if (!ambient) m = m.haloBehind(halo).background(WatchColors.Sos, CircleShape)
    m = m.border(2.dp, if (ambient) WatchColors.TextSoft else WatchColors.Text, CircleShape).clip(CircleShape).then(gesture)
    if (onClick != null) m = m.clickable(role = Role.Button, onClick = onClick)
    Box(m.clearAndSetSemantics { this.contentDescription = contentDescription; if (live) liveRegion = LiveRegionMode.Polite }, contentAlignment = Alignment.Center) {
        val font = with(LocalDensity.current) { textSize.toSp() }
        Text(text, style = watchText(font, FontWeight.Bold, 1f), color = WatchColors.OnSos, maxLines = 1, softWrap = false)
    }
}

/** Centered text on a page or in a list: the age line, a headline, an explanation. */
@Composable
fun StatusText(
    text: String,
    modifier: Modifier = Modifier,
    style: TextStyle = WatchType.Body,
    color: Color = WatchColors.TextSoft,
    sidePadding: Dp = 20.dp,
) = StatusText(AnnotatedString(text), modifier, style, color, sidePadding)

/**
 * The same for text with a word in bold ("Does not call emergency services"). Line breaks in the text are the boards';
 * they hold as long as every line fits, otherwise (large system text) the text finds its own, evenly filled, lines.
 */
@Composable
fun StatusText(
    text: AnnotatedString,
    modifier: Modifier = Modifier,
    style: TextStyle = WatchType.Body,
    color: Color = WatchColors.TextSoft,
    sidePadding: Dp = 20.dp,
) {
    val need = remember { TextNeed() }
    val room = LocalConfiguration.current.screenWidthDp.dp - sidePadding * 2
    val asDrawn = '\n' !in text.text || fitsLineByLine(text, style, room)
    Text(
        if (asDrawn) text else remember(text) { AnnotatedString(text.text.replace('\n', ' '), text.spanStyles) },
        modifier = modifier.then(remember(need) { NeedsRoom(need) }).edgeFade().fillMaxWidth().padding(horizontal = sidePadding),
        style = if (asDrawn && '\n' in text.text) style else style.copy(lineBreak = LineBreak.Heading),
        color = color,
        textAlign = TextAlign.Center,
        onTextLayout = { need.lines = it },
    )
}

@Composable
private fun fitsLineByLine(text: AnnotatedString, style: TextStyle, room: Dp): Boolean {
    val measurer = rememberTextMeasurer(cacheSize = 1)
    val density = LocalDensity.current
    return remember(text, style, room, density) {
        measurer.measure(text, style, softWrap = false).size.width <= with(density) { room.toPx() }
    }
}
