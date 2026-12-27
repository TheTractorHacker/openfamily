package app.openfamily.wear.tile

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import androidx.wear.watchface.complications.datasource.SuspendingComplicationDataSourceService
import app.openfamily.wear.MainActivity
import app.openfamily.wear.data.LastLocation
import app.openfamily.wear.data.SnapshotRepository
import app.openfamily.wear.logic.Surfaces
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Watch-face complication: nearest member, unread count and sharing state; a tap opens the app.
 * Updated only when the phone sends a new snapshot (UPDATE_PERIOD_SECONDS = 0).
 *
 * It supplies two texts (and no icon, as on the boards). Font, colors, size and shape are the watch face's.
 */
class NearestComplicationService : SuspendingComplicationDataSourceService() {
    override fun getPreviewData(type: ComplicationType): ComplicationData? = when (type) {
        ComplicationType.SHORT_TEXT -> data(type, Surfaces.Lines("Sam", "2m", "Nearest: Sam, 2 min ago"), null)
        ComplicationType.LONG_TEXT -> data(type, Surfaces.Lines("Sam, 2 min ago", "Sharing on", "Nearest: Sam, 2 min ago. Sharing on"), null)
        else -> null
    }

    override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationData? =
        withContext(Dispatchers.Default) { build(request.complicationType) } // first call reads disk and parses JSON

    private fun build(type: ComplicationType): ComplicationData? {
        SnapshotRepository.restore(this)
        val s = SnapshotRepository.snapshot.value
        val here = LastLocation.get(this)
        val now = System.currentTimeMillis()
        val lines = when (type) {
            ComplicationType.SHORT_TEXT -> Surfaces.short(s, here, now)
            ComplicationType.LONG_TEXT -> Surfaces.long(s, here, now)
            else -> return null
        }
        return data(type, lines, openApp(this))
    }

    internal companion object {
        fun data(type: ComplicationType, lines: Surfaces.Lines, tap: PendingIntent?): ComplicationData? {
            val text = plain(lines.text)
            val description = plain(lines.description)
            val title = lines.title?.let(::plain)
            return when (type) {
                ComplicationType.SHORT_TEXT -> ShortTextComplicationData.Builder(text, description).setTitle(title).setTapAction(tap).build()
                ComplicationType.LONG_TEXT -> LongTextComplicationData.Builder(text, description).setTitle(title).setTapAction(tap).build()
                else -> null
            }
        }

        fun openApp(context: Context): PendingIntent = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        private fun plain(s: String) = PlainComplicationText.Builder(s).build()
    }
}
