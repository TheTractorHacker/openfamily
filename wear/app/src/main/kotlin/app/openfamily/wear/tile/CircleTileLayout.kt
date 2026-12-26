package app.openfamily.wear.tile

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ColorBuilders.argb
import androidx.wear.protolayout.DeviceParametersBuilders.DeviceParameters
import androidx.wear.protolayout.DeviceParametersBuilders.SCREEN_SHAPE_RECT
import androidx.wear.protolayout.DimensionBuilders.dp
import androidx.wear.protolayout.DimensionBuilders.expand
import androidx.wear.protolayout.DimensionBuilders.sp
import androidx.wear.protolayout.LayoutElementBuilders.Box
import androidx.wear.protolayout.LayoutElementBuilders.ColorFilter
import androidx.wear.protolayout.LayoutElementBuilders.Column
import androidx.wear.protolayout.LayoutElementBuilders.FONT_WEIGHT_BOLD
import androidx.wear.protolayout.LayoutElementBuilders.FONT_WEIGHT_NORMAL
import androidx.wear.protolayout.LayoutElementBuilders.FontSetting
import androidx.wear.protolayout.LayoutElementBuilders.FontStyle
import androidx.wear.protolayout.LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER
import androidx.wear.protolayout.LayoutElementBuilders.HORIZONTAL_ALIGN_START
import androidx.wear.protolayout.LayoutElementBuilders.Image
import androidx.wear.protolayout.LayoutElementBuilders.LayoutElement
import androidx.wear.protolayout.LayoutElementBuilders.Row
import androidx.wear.protolayout.LayoutElementBuilders.Spacer
import androidx.wear.protolayout.LayoutElementBuilders.TEXT_ALIGN_CENTER
import androidx.wear.protolayout.LayoutElementBuilders.TEXT_ALIGN_START
import androidx.wear.protolayout.LayoutElementBuilders.TEXT_OVERFLOW_ELLIPSIZE_END
import androidx.wear.protolayout.LayoutElementBuilders.Text
import androidx.wear.protolayout.LayoutElementBuilders.VERTICAL_ALIGN_CENTER
import androidx.wear.protolayout.LayoutElementBuilders.VERTICAL_ALIGN_TOP
import androidx.wear.protolayout.ModifiersBuilders.Background
import androidx.wear.protolayout.ModifiersBuilders.Border
import androidx.wear.protolayout.ModifiersBuilders.Clickable
import androidx.wear.protolayout.ModifiersBuilders.Corner
import androidx.wear.protolayout.ModifiersBuilders.Modifiers
import androidx.wear.protolayout.ModifiersBuilders.Padding
import androidx.wear.protolayout.ModifiersBuilders.Semantics
import androidx.wear.protolayout.ResourceBuilders
import app.openfamily.wear.R
import app.openfamily.wear.logic.RoundGeometry
import app.openfamily.wear.logic.Surfaces
import app.openfamily.wear.ui.WatchColors
import app.openfamily.wear.ui.WatchSizes
import app.openfamily.wear.ui.inkOn
import kotlin.math.ceil
import kotlin.math.max

/**
 * Draws the "Circle" tile like its boards (WearTile, WearTileWaiting): sizes are the board's px divided by two. The
 * system renders it, in the system font: a tile cannot bring its own.
 */
internal class CircleTileLayout(private val packageName: String, private val device: DeviceParameters) {
    private val fontScale = device.fontScale.takeIf { it > 0f } ?: 1f
    // As in the app: on a larger watch the empty space grows, rows and text do not.
    private val boardScale = max(device.screenHeightDp / 198f, 1f)

    private val density = device.screenDensity.takeIf { it > 0f } ?: 2f

    /** The renderer rounds every size to pixels; doing it here keeps the roundings from adding up down the page. */
    private fun wholePx(size: Float) = ceil(size * density - 0.01f) / density

    fun build(tile: Surfaces.Tile): LayoutElement {
        val page = Page()
        page.add(20f, 13.75f * fontScale, line("Orbitly", 11f, Weight.Bold, WatchColors.Lime, 13.75f, described = true))
        when {
            !tile.signedIn -> page.message(PHONE, WatchColors.Lime, "Open Orbitly\non your phone")
            tile.people.isEmpty() -> page.message(PEOPLE, WatchColors.TextMuted, "No one to show yet")
            else -> tile.people.forEachIndexed { i, p ->
                val height = max(ROW, (NAME_LINE + DETAIL_LINE) * fontScale + 8f)
                page.add(42f + i * 49f, height, gap = 4f) { top -> personRow(p, top, height) }
            }
        }
        tile.messages?.let { page.add(145f, 13.75f * fontScale, line(it, 11f, Weight.SemiBold, WatchColors.Lime, 13.75f, described = true)) }
        return Box.Builder()
            .setWidth(expand()).setHeight(expand())
            .setHorizontalAlignment(HORIZONTAL_ALIGN_CENTER)
            .setVerticalAlignment(VERTICAL_ALIGN_TOP)
            .setModifiers(
                Modifiers.Builder().setClickable(open("open")).setSemantics(says("Open Orbitly"))
                    .setBackground(Background.Builder().setColor(argb(WatchColors.Black.toArgb())).build()).build(),
            )
            .addContent(page.column.build())
            .build()
    }

    /** Puts items at the board's distance from the top; an item moves down when large text made the one above it grow. */
    private inner class Page {
        val column: Column.Builder = Column.Builder().setWidth(expand()).setHorizontalAlignment(HORIZONTAL_ALIGN_CENTER)
        private var end = 0f

        fun add(top: Float, height: Float, item: LayoutElement) = add(top, height) { item }

        fun add(top: Float, height: Float, gap: Float = 3f, item: (top: Float) -> LayoutElement) {
            val y = wholePx((top * boardScale).let { if (end <= it) it else end + gap })
            column.addContent(Spacer.Builder().setHeight(dp(y - end)).build()).addContent(item(y))
            end = y + wholePx(height)
        }

        fun message(icon: String, tint: Color, text: String) {
            val lines = text.count { it == '\n' } + 1
            add(48f, 44f, iconBubble(icon, tint))
            add(102f, 17.5f * lines * fontScale, line(text, 14f, Weight.SemiBold, WatchColors.Text, 17.5f, described = true))
        }
    }

    private fun personRow(p: Surfaces.TilePerson, top: Float, height: Float): LayoutElement {
        val inset = RoundGeometry.rowInset(
            top * density, height * density, height / 2 * density, device.screenWidthDp * density, device.screenHeightDp * density,
            WatchSizes.SideMargin.value * density, WatchSizes.RimMargin.value * density, round = device.screenShape != SCREEN_SHAPE_RECT,
        ) / density
        val texts = Column.Builder().setWidth(expand()).setHorizontalAlignment(HORIZONTAL_ALIGN_START)
            .addContent(line(p.name, 13f, Weight.SemiBold, WatchColors.Text, NAME_LINE, start = true))
            .addContent(line(p.detail, 10f, null, WatchColors.TextMuted, DETAIL_LINE, start = true))
            .build()
        return Row.Builder()
            .setWidth(dp(device.screenWidthDp - 2 * inset)).setHeight(dp(height))
            .setVerticalAlignment(VERTICAL_ALIGN_CENTER)
            .setModifiers(
                Modifiers.Builder()
                    .setClickable(open("person"))
                    .setSemantics(says("${p.name}, ${p.detail}"))
                    .setBackground(fill(WatchColors.Row, height / 2))
                    .setBorder(Border.Builder().setWidth(dp(0.5f)).setColor(argb(WatchColors.RowBorder.toArgb())).build())
                    .setPadding(Padding.Builder().setStart(dp(7.5f)).setEnd(dp(10.5f)).build())
                    .build(),
            )
            .addContent(initials(p))
            .addContent(Spacer.Builder().setWidth(dp(6f)).build())
            .addContent(texts)
            .build()
    }

    private fun initials(p: Surfaces.TilePerson): LayoutElement {
        val two = p.initials.length > 1
        // Sized with the circle, not with the system text, so two letters always fit.
        val size = 26f * (if (two) 0.38f else 0.44f) / fontScale
        return Box.Builder().setWidth(dp(26f)).setHeight(dp(26f))
            .setHorizontalAlignment(HORIZONTAL_ALIGN_CENTER).setVerticalAlignment(VERTICAL_ALIGN_CENTER)
            .setModifiers(Modifiers.Builder().setBackground(fill(Color(p.color), 13f)).build())
            .addContent(Text.Builder().setText(p.initials.take(2)).setMaxLines(1).setFontStyle(font(size, Weight.Bold, inkOn(Color(p.color)))).build())
            .build()
    }

    private fun iconBubble(icon: String, tint: Color): LayoutElement =
        Box.Builder().setWidth(dp(44f)).setHeight(dp(44f))
            .setHorizontalAlignment(HORIZONTAL_ALIGN_CENTER).setVerticalAlignment(VERTICAL_ALIGN_CENTER)
            .setModifiers(Modifiers.Builder().setBackground(fill(WatchColors.Row, 22f)).build())
            .addContent(
                Image.Builder().setResourceId(icon).setWidth(dp(23.5f)).setHeight(dp(23.5f))
                    .setColorFilter(ColorFilter.Builder().setTint(argb(tint.toArgb())).build()).build(),
            )
            .build()

    /**
     * Text in a box as high as its line on the board: the renderer's own line height only works between lines.
     * A line that does not fit ends in "...". [described]: a screen reader stops here; rows describe themselves.
     */
    @Suppress("DEPRECATION") // ELLIPSIZE needs a newer renderer; for a line that fills its box the two are the same.
    private fun line(
        text: String, size: Float, weight: Weight?, color: Color, lineHeight: Float,
        start: Boolean = false, described: Boolean = false,
    ): LayoutElement {
        val lines = text.count { it == '\n' } + 1
        val box = Box.Builder().setWidth(expand()).setHeight(dp(lineHeight * lines * fontScale))
            .setHorizontalAlignment(if (start) HORIZONTAL_ALIGN_START else HORIZONTAL_ALIGN_CENTER)
            .setVerticalAlignment(VERTICAL_ALIGN_CENTER)
            .addContent(
                Text.Builder().setText(text).setMaxLines(lines).setLineHeight(sp(lineHeight))
                    .setMultilineAlignment(if (start) TEXT_ALIGN_START else TEXT_ALIGN_CENTER)
                    .setOverflow(TEXT_OVERFLOW_ELLIPSIZE_END).setFontStyle(font(size, weight, color)).build(),
            )
        if (described) box.setModifiers(Modifiers.Builder().setSemantics(says(text.replace('\n', ' '))).build())
        return box.build()
    }

    /** SemiBold is a step of the variable system font; a watch without it shows bold. */
    private enum class Weight { SemiBold, Bold }

    private fun font(size: Float, weight: Weight?, color: Color): FontStyle {
        val b = FontStyle.Builder().setSize(sp(size)).setColor(argb(color.toArgb())).setWeight(if (weight == null) FONT_WEIGHT_NORMAL else FONT_WEIGHT_BOLD)
        if (weight == Weight.SemiBold) b.setSettings(FontSetting.weight(600))
        return b.build()
    }

    private fun fill(color: Color, corner: Float) =
        Background.Builder().setColor(argb(color.toArgb())).setCorner(Corner.Builder().setRadius(dp(corner)).build()).build()

    private fun says(text: String) = Semantics.Builder().setContentDescription(text).build()

    private fun open(id: String) = Clickable.Builder().setId(id)
        .setOnClick(
            ActionBuilders.LaunchAction.Builder().setAndroidActivity(
                ActionBuilders.AndroidActivity.Builder().setPackageName(packageName).setClassName("app.openfamily.wear.MainActivity").build(),
            ).build(),
        )
        .build()

    companion object {
        /** Change it when [resources] changes: the system keeps the old ones otherwise. */
        const val RES_VERSION = "2"
        private const val PHONE = "phone"
        private const val PEOPLE = "people"
        private const val ROW = 43f
        private const val NAME_LINE = 15.6f
        private const val DETAIL_LINE = 12.5f

        fun resources(): ResourceBuilders.Resources = ResourceBuilders.Resources.Builder().setVersion(RES_VERSION)
            .addIdToImageMapping(PHONE, drawable(R.drawable.ic_phone))
            .addIdToImageMapping(PEOPLE, drawable(R.drawable.ic_people))
            .build()

        private fun drawable(id: Int) = ResourceBuilders.ImageResource.Builder()
            .setAndroidResourceByResId(ResourceBuilders.AndroidImageResourceByResId.Builder().setResourceId(id).build()).build()
    }
}
