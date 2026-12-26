package app.openfamily.wear

import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.Presenter
import app.openfamily.wear.logic.Surfaces
import app.openfamily.wear.logic.Surfaces.Lines
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private const val NOW = 1_767_225_600_000L
private const val MIN = 60_000L

/** The words of the tile and complication boards (WearTile, WearTileWaiting, WearComplication, ...New, ...Out). */
class SurfacesTest {
    private val here = Presenter.Here(40.0, -75.0)

    private fun member(id: String, name: String, lat: Double?, lon: Double?, ageMin: Long, you: Boolean = false) = Snapshot.Member(
        id, name, name.take(1), 0, lat, lon, NOW - ageMin * MIN, 50, Snapshot.State.None, null, "", "", "", null, false, you,
    )

    private val alex = member("alex", "Alex", 40.0, -75.0, 0, you = true)
    private val sam = member("sam", "Sam", 40.0327, -74.9573, 2)
    private val jordan = member("jordan", "Jordan", 40.0203, -75.0, 0)
    private val far = member("far", "Kim", 41.0, -75.0, 1)

    private fun snap(vararg m: Snapshot.Member, unread: Int = 0, paused: Boolean = false, signedIn: Boolean = true) = Snapshot(
        ts = NOW, signedIn = signedIn, unread = unread, members = m.toList(),
        sharing = if (paused) Snapshot.Sharing.Paused else Snapshot.Sharing.On,
    )

    @Test fun tileShowsTheTwoNearest() {
        val t = Surfaces.tile(snap(alex, far, sam, jordan, unread = 2), here, NOW, metric = false)
        assertEquals(listOf("Jordan" to "1.4 mi · just now", "Sam" to "3.2 mi · 2 min ago"), t.people.map { it.name to it.detail })
        assertEquals("2 new messages", t.messages)
    }

    @Test fun tileWithoutLocationShowsTheLastSeen() {
        val t = Surfaces.tile(snap(alex, sam, far, jordan, unread = 1), null, NOW, metric = false)
        assertEquals(listOf("Jordan" to "just now", "Kim" to "1 min ago"), t.people.map { it.name to it.detail })
        assertEquals("1 new message", t.messages)
    }

    @Test fun tileWaitingAndEmpty() {
        assertFalse(Surfaces.tile(null, here, NOW, false).signedIn)
        assertFalse(Surfaces.tile(snap(sam, signedIn = false), here, NOW, false).signedIn)
        val nobody = Surfaces.tile(snap(alex, member("x", "X", null, null, 0)), here, NOW, false)
        assertTrue(nobody.signedIn && nobody.people.isEmpty())
        assertNull(nobody.messages)
    }

    @Test fun complicationNearest() {
        val s = snap(alex, sam)
        assertEquals(Lines("Sam", "2m", "Nearest: Sam, 2 min ago"), Surfaces.short(s, here, NOW))
        assertEquals(Lines("Sam, 2 min ago", "Sharing on", "Nearest: Sam, 2 min ago. Sharing on"), Surfaces.long(s, here, NOW))
    }

    @Test fun complicationPausedWithMessages() {
        val s = snap(alex, sam, unread = 2, paused = true)
        assertEquals(Lines("2 new", "Chat", "2 unread messages"), Surfaces.short(s, here, NOW))
        assertEquals("Sharing paused · 2 new", Surfaces.long(s, here, NOW).title)
        assertEquals("Sam, 2 min ago", Surfaces.long(s, here, NOW).text)
        assertEquals("Paused", Surfaces.short(s.copy(unread = 0), here, NOW).text)
    }

    @Test fun complicationSignedOutClaimsNothing() {
        for (s in listOf(null, snap(sam, signedIn = false))) {
            assertEquals(Lines("--", "Orbitly", "Open Orbitly on your phone"), Surfaces.short(s, here, NOW))
            assertEquals(Lines("Open Orbitly on your phone", "Orbitly", "Open Orbitly on your phone"), Surfaces.long(s, here, NOW))
        }
    }

    @Test fun shortAges() {
        fun title(age: Long) = Surfaces.short(snap(sam.copy(fixAt = NOW - age)), null, NOW).title
        assertEquals("now", title(30_000))
        assertEquals("59m", title(59 * MIN))
        assertEquals("3h", title(180 * MIN))
        assertEquals("4d", title(4 * 1440 * MIN))
        assertNull(Surfaces.short(snap(sam.copy(fixAt = null)), null, NOW).title)
    }
}
