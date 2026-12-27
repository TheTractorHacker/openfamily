package app.openfamily.wear.shots

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.runtime.Composable
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.wear.compose.foundation.lazy.ScalingLazyListState
import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.Commands.Cmd
import app.openfamily.wear.logic.Geo
import app.openfamily.wear.logic.SosState
import app.openfamily.wear.ui.AlertsContent
import app.openfamily.wear.ui.ChatContent
import app.openfamily.wear.ui.CheckInContent
import app.openfamily.wear.ui.CompassState
import app.openfamily.wear.ui.DirectionContent
import app.openfamily.wear.ui.HomeContent
import app.openfamily.wear.ui.PeopleContent
import app.openfamily.wear.ui.PersonContent
import app.openfamily.wear.ui.SharingContent
import app.openfamily.wear.ui.SosContent
import org.junit.Test

/** Every in-app screen of the mockups, in the state of the board with the same name, and the states no board shows (`extra/`). */
open class BoardShots : WatchShots() {
    /** Draws one board; the subclasses below draw the same on other watches. */
    protected open fun draw(name: String, ambient: Boolean = false, act: () -> Unit = {}, content: @Composable () -> Unit) =
        // The spinner is about where the board has it after this time.
        shot(name, ambient = ambient, settleMs = 4_300, act = act, content = content)

    private fun toEnd(s: ScrollableState): () -> Unit = {
        compose.runOnUiThread { s.dispatchRawDelta(2_000f) }
        // Some pages grow a little once they have moved.
        repeat(5) { compose.mainClock.advanceTimeBy(100); compose.waitForIdle() }
        compose.runOnUiThread { s.dispatchRawDelta(2_000f) }
    }

    @Composable
    private fun Home(snap: Snapshot? = ShotData.snapshot(), connected: Boolean = true, state: ScalingLazyListState = ScalingLazyListState(0)) =
        HomeContent(snap, connected, restored = true, here = { null }, go = {}, state = state)

    @Test fun home() { val s = ScalingLazyListState(0); draw("WearHome") { Home(state = s) } }
    @Test fun home2() { val s = ScalingLazyListState(0); draw("WearHome2", act = toEnd(s)) { Home(state = s) } }
    @Test fun offline() { val s = ScalingLazyListState(0); draw("WearOffline") { Home(ShotData.snapshot(minutesOld = 25), connected = false, state = s) } }
    @Test fun signIn() = draw("WearSignIn") { Home(null) }
    @Test fun ambient() = draw("WearAmbient", ambient = true) { Home(ShotData.snapshot(members = listOf(ShotData.alex, ShotData.sam))) }
    @Test fun homeQuiet() {
        val s = ScalingLazyListState(0)
        draw("extra/HomeQuietEnd", act = toEnd(s)) { Home(ShotData.snapshot(sharing = Snapshot.Sharing.Paused, unread = 0, alerts = emptyList()), state = s) }
    }

    // As on the board: Sam was seen after Jordan, and the watch does not know where it is.
    @Test fun people() = draw("WearPeople") {
        PeopleContent(ShotData.snapshot(members = listOf(ShotData.alex, ShotData.sam, ShotData.jordan.copy(fixAt = System.currentTimeMillis() - 3 * ShotData.MINUTE))), null) {}
    }
    @Test fun peopleEmpty() = draw("WearPeopleEmpty") { PeopleContent(ShotData.snapshot(members = emptyList()), null) {} }

    @Composable
    private fun Person(id: String, s: ScrollState = ScrollState(0)) = PersonContent(ShotData.snapshot(), id, ShotData.here, {}, {}, scroll = s)

    @Test fun person() { val s = ScrollState(0); draw("WearPerson") { Person("sam", s) } }
    @Test fun person2() { val s = ScrollState(0); draw("WearPerson2", act = toEnd(s)) { Person("sam", s) } }
    /** Stopped on the way: no line may lie under the short title. */
    @Test fun personPartly() = listOf(28, 32, 36, 40).forEach { dp ->
        val s = ScrollState(0)
        draw("extra/PersonScrolled$dp", act = { compose.runOnUiThread { s.dispatchRawDelta(dp * 2f) } }) { Person("sam", s) }
    }
    @Test fun personGone() = draw("WearPersonGone") { Person("nobody") }
    @Test fun personYou() { val s = ScrollState(0); draw("extra/PersonYou") { Person("alex", s) } }

    @Composable
    private fun Direction(here: Boolean = true, member: Snapshot.Member = ShotData.sam, setUp: CompassState.() -> Unit = {}) {
        val h = ShotData.here.takeIf { here }
        val bearing = h?.let { if (member.hasPosition) Geo.bearingDeg(it.lat, it.lon, member.lat!!, member.lon!!) else null }
        DirectionContent(member, h, bearing, CompassState().apply { arrowDeg.floatValue = 38f; northDeg.floatValue = -30f; hasReading = true; setUp() })
    }

    @Test fun direction() = draw("WearDirection") { Direction() }
    @Test fun directionCal() = draw("WearDirectionCal") { Direction { needsCalibration = true } }
    @Test fun directionNoLoc() = draw("WearDirectionNoLoc") { Direction(here = false) }
    @Test fun directionNoPosition() = draw("extra/DirectionNoPosition") { Direction(member = ShotData.sam.copy(lat = null, lon = null)) }
    @Test fun directionNoCompass() = draw("extra/DirectionNoCompass") { Direction { hasSensor = false; hasReading = false } }

    @Composable
    private fun Sharing(on: Snapshot.Sharing, status: CommandStatus = CommandStatus.Idle) = SharingContent(ShotData.snapshot(sharing = on), status, {}, {}, {})

    @Test fun sharing() = draw("WearSharing") { Sharing(Snapshot.Sharing.On) }
    @Test fun sharingPaused() = draw("WearSharingPaused") { Sharing(Snapshot.Sharing.Paused) }
    @Test fun sharingSending() = draw("extra/Sending") { Sharing(Snapshot.Sharing.On, CommandStatus.Sending(Cmd.Pause, "15")) }

    @Test fun sharingOff() = draw("extra/SharingOffOnPhone") { Sharing(Snapshot.Sharing.Paused, CommandStatus.Sent(Cmd.Resume)) }
    @Test fun pauseSent() = draw("extra/PauseSent") { Sharing(Snapshot.Sharing.On, CommandStatus.Sent(Cmd.Pause, "15")) }

    @Composable
    private fun CheckIn(status: CommandStatus) = CheckInContent(status, {}, {}, {})

    @Test fun checkIn() = draw("WearCheckIn") { CheckIn(CommandStatus.Idle) }
    @Test fun checkInSent() = draw("WearCheckInSent") { CheckIn(CommandStatus.Sent(Cmd.CheckIn)) }
    @Test fun notSent() = draw("WearNotSent") { CheckIn(CommandStatus.NotSent(Cmd.CheckIn)) }
    @Test fun notSentReason() = draw("extra/NotSentReason") { CheckIn(CommandStatus.NotSent(Cmd.CheckIn, "Open Orbitly on your phone first.")) }
    @Test fun noAnswer() = draw("extra/NoAnswer") { CheckIn(CommandStatus.NoAnswer(Cmd.CheckIn)) }
    @Test fun noAnswerReason() = draw("extra/NoAnswerReason") { CheckIn(CommandStatus.NoAnswer(Cmd.CheckIn, "The phone could not do it. Check its connection.")) }

    @Composable
    private fun Chat(s: ScalingLazyListState, status: CommandStatus = CommandStatus.Idle, unread: Int = 2) = ChatContent(unread, status, {}, {}, s)

    @Test fun chat() { val s = ScalingLazyListState(0); draw("WearChat") { Chat(s) } }
    @Test fun chat2() { val s = ScalingLazyListState(0); draw("WearChat2", act = toEnd(s)) { Chat(s) } }
    @Test fun chatSent() { val s = ScalingLazyListState(0); draw("WearChatSent") { Chat(s, CommandStatus.Sent(Cmd.Reply, "ok")) } }
    @Test fun chatNoUnread() { val s = ScalingLazyListState(0); draw("extra/ChatNoUnread") { Chat(s, unread = 0) } }

    @Test fun alerts() = draw("WearAlerts") { AlertsContent(listOf(ShotData.sosFromJordan, ShotData.checkInFromSam), CommandStatus.Idle, {}, {}) }
    @Test fun alertsEmpty() = draw("WearAlertsEmpty") { AlertsContent(emptyList(), CommandStatus.Idle, {}, {}) }

    @Composable
    private fun Sos(phase: SosState.Phase, status: CommandStatus = CommandStatus.Idle, progress: Float = 0f) =
        SosContent(phase, 3, status, { progress }, { SosState() }, {}, {}, {}, {})

    @Test fun sos() = draw("WearSos") { Sos(SosState.Phase.Idle) }
    @Test fun sosHold() = draw("WearSosHold") { Sos(SosState.Phase.Holding, progress = 0.6f) }
    @Test fun sosCountdown() = draw("WearSosCountdown") { Sos(SosState.Phase.Countdown) }
    @Test fun sosSending() = draw("WearSosSending") { Sos(SosState.Phase.Sending, CommandStatus.Sending(Cmd.Sos)) }
    @Test fun sosSent() = draw("WearSosSent") { Sos(SosState.Phase.Sending, CommandStatus.Sent(Cmd.Sos)) }
    @Test fun sosFailed() = draw("WearSosFailed") { Sos(SosState.Phase.Sending, CommandStatus.NotSent(Cmd.Sos)) }
    @Test fun sosNoAnswer() = draw("WearSosNoAnswer") { Sos(SosState.Phase.Sending, CommandStatus.NoAnswer(Cmd.Sos)) }
    @Test fun sosFailedReason() = draw("extra/SosFailedReason") { Sos(SosState.Phase.Sending, CommandStatus.NotSent(Cmd.Sos, "Open Orbitly on your phone first.")) }
    @Test fun sosTooSoon() = draw("extra/SosTooSoon") { Sos(SosState.Phase.Sending, CommandStatus.NoAnswer(Cmd.Sos, tooSoon = true)) }
    @Test fun sosEarlierSent() = draw("extra/SosEarlierSent") { Sos(SosState.Phase.Sending, CommandStatus.NotSent(Cmd.Sos, earlierSent = true)) }
    @Test fun sosInterrupted() = draw("extra/SosInterrupted") { Sos(SosState.Phase.Interrupted) }

    /** What a finger does: up three times, away from the SOS button, which keeps a finger to itself. */
    protected fun swipeToEnd() = repeat(3) {
        compose.onRoot().performTouchInput { swipe(Offset(width * 0.2f, height * 0.7f), Offset(width * 0.2f, height * 0.25f), 200) }
        repeat(15) { compose.mainClock.advanceTimeBy(100); compose.waitForIdle() }
    }
}

class SmallBoardShots : BoardShots() {
    override fun draw(name: String, ambient: Boolean, act: () -> Unit, content: @Composable () -> Unit) = shot("192/$name", ambient, Watch.Small, act = act, content = content)
}

class LargeBoardShots : BoardShots() {
    override fun draw(name: String, ambient: Boolean, act: () -> Unit, content: @Composable () -> Unit) = shot("227/$name", ambient, Watch.Large, act = act, content = content)
}

class BigTextBoardShots : BoardShots() {
    override fun draw(name: String, ambient: Boolean, act: () -> Unit, content: @Composable () -> Unit) = shot("text130/$name", ambient, fontScale = 1.3f, act = act, content = content)
}

class AmbientBoardShots : BoardShots() {
    override fun draw(name: String, ambient: Boolean, act: () -> Unit, content: @Composable () -> Unit) = shot("ambient/$name", true, act = act, content = content)
}

class SmallBigTextBoardShots : BoardShots() {
    override fun draw(name: String, ambient: Boolean, act: () -> Unit, content: @Composable () -> Unit) = shot("text130/192/$name", ambient, Watch.Small, fontScale = 1.3f, act = act, content = content)
}

/** The same after swiping to the end: everything must be readable at rest or here. */
class BigTextEndBoardShots : BoardShots() {
    override fun draw(name: String, ambient: Boolean, act: () -> Unit, content: @Composable () -> Unit) = shot("text130/end/$name", ambient, fontScale = 1.3f, act = ::swipeToEnd, content = content)
}

class SmallBigTextEndBoardShots : BoardShots() {
    override fun draw(name: String, ambient: Boolean, act: () -> Unit, content: @Composable () -> Unit) = shot("text130/192/end/$name", ambient, Watch.Small, fontScale = 1.3f, act = ::swipeToEnd, content = content)
}
