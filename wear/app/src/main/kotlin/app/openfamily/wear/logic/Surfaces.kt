package app.openfamily.wear.logic

import app.openfamily.wear.data.Snapshot

/** What the tile and the watch face complication say. Pure functions, unit tested; drawing is in the `tile` package. */
object Surfaces {
    const val OPEN_ON_PHONE = "Open Orbitly on your phone"
    private const val TILE_PEOPLE = 2

    data class TilePerson(val name: String, val initials: String, val color: Int, val detail: String)

    /** [people] is empty when nobody has a position; [messages] is null when nothing is unread. */
    data class Tile(val signedIn: Boolean, val people: List<TilePerson> = emptyList(), val messages: String? = null)

    /** The nearest people, or the most recently seen when the watch has no location. */
    fun tile(s: Snapshot?, here: Presenter.Here?, nowMs: Long, metric: Boolean): Tile {
        if (s == null || !s.signedIn) return Tile(signedIn = false)
        val people = Presenter.sorted(s.members.filter { !it.isYou && it.hasPosition }, here).take(TILE_PEOPLE).map { m ->
            val distance = here?.let { Presenter.distanceTo(m, it) }?.let { Geo.formatDistance(it, metric) }
            TilePerson(m.name, m.initials, m.color, listOfNotNull(distance, Format.age(nowMs, m.fixAt)).joinToString(" · "))
        }
        val messages = when {
            s.unread <= 0 -> null
            s.unread == 1 -> "1 new message"
            else -> "${s.unread} new messages"
        }
        return Tile(true, people, messages)
    }

    /** The two lines of a complication ([title] is the small one) and what a screen reader says. */
    data class Lines(val text: String, val title: String?, val description: String)

    /** Small round slot: unread messages first, then paused sharing, then the nearest person. */
    fun short(s: Snapshot?, here: Presenter.Here?, nowMs: Long): Lines {
        if (s == null || !s.signedIn) return Lines("--", "Orbitly", OPEN_ON_PHONE)
        val nearest = Presenter.nearest(s, here)
        return when {
            s.unread > 0 -> Lines("${s.unread} new", "Chat", if (s.unread == 1) "1 unread message" else "${s.unread} unread messages")
            s.sharing == Snapshot.Sharing.Paused -> Lines("Paused", "Sharing", "Location sharing is paused")
            nearest != null -> Lines(nearest.name.take(SHORT_MAX), shortAge(nowMs, nearest.fixAt), "Nearest: ${nearest.name}, ${Format.age(nowMs, nearest.fixAt)}")
            else -> Lines("On", "Sharing", "Location sharing is on")
        }
    }

    /** Wide slot: the nearest person, with the sharing state and unread count above. */
    fun long(s: Snapshot?, here: Presenter.Here?, nowMs: Long): Lines {
        // Says nothing about sharing: a signed-out watch does not know.
        if (s == null || !s.signedIn) return Lines(OPEN_ON_PHONE, "Orbitly", OPEN_ON_PHONE)
        val who = Presenter.nearest(s, here)?.let { "${it.name}, ${Format.age(nowMs, it.fixAt)}" }
        val state = listOfNotNull(Presenter.sharingLabel(s), s.unread.takeIf { it > 0 }?.let { "$it new" }).joinToString(" · ")
        return Lines(who ?: "No one yet", state, if (who != null) "Nearest: $who. $state" else "No one to show yet. $state")
    }

    /** "now", "2m", "3h", "4d"; null when unknown. A short complication has room for about seven letters. */
    private fun shortAge(nowMs: Long, atMs: Long?): String? = when {
        atMs == null || atMs <= 0 -> null
        nowMs - atMs < 60_000 -> "now"
        else -> Format.age(nowMs, atMs).removeSuffix(" ago").replace(" min", "m").replace(" ", "")
    }

    private const val SHORT_MAX = 7
}
