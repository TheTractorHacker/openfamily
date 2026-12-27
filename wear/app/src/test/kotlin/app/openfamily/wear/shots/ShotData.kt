package app.openfamily.wear.shots

import app.openfamily.wear.data.Snapshot
import app.openfamily.wear.logic.Presenter

/** The people and numbers of the mockups, in the form the phone sends them. For screenshot tests only. */
object ShotData {
    const val MINUTE = 60_000L
    private val now get() = System.currentTimeMillis()

    /** The wearer. Sam is 3.2 mi to the north-east of here, Jordan 1.4 mi away. */
    val here = Presenter.Here(40.0000, -75.0000)

    fun member(
        id: String, name: String, color: Long, line: String, battery: Int,
        lat: Double? = here.lat, lon: Double? = here.lon, minutesOld: Long = 0,
        state: Snapshot.State = Snapshot.State.AtPlace, place: String = "", address: String = "", you: Boolean = false, speedKmh: Int? = null,
    ) = Snapshot.Member(
        id = id, name = name, initials = name.take(1), color = color.toInt(), lat = lat, lon = lon,
        fixAt = now - minutesOld * MINUTE, battery = battery, state = state, speedKmh = speedKmh, place = place,
        address = address, line = line, isPrivate = false, isYou = you,
    )

    val alex get() = member("alex", "Alex", 0xFFA3E635, "At Home since 7:30 AM", 86, place = "Home", you = true)
    val sam get() = member("sam", "Sam", 0xFF7DD3FC, "At Work since 9:02 AM", 54, here.lat + 0.0327, here.lon + 0.0427, minutesOld = 2, place = "Work", address = "Cedar Ave")
    val jordan get() = member("jordan", "Jordan", 0xFFF9A8D4, "Driving 30 mph", 71, here.lat + 0.0203, here.lon, state = Snapshot.State.Driving, speedKmh = 48)

    fun snapshot(
        members: List<Snapshot.Member> = listOf(alex, sam, jordan),
        minutesOld: Long = 0,
        sharing: Snapshot.Sharing = Snapshot.Sharing.On,
        unread: Int = 2,
        alerts: List<Snapshot.Alert> = listOf(sosFromJordan, checkInFromSam),
    ) = Snapshot(
        ts = now - minutesOld * MINUTE, signedIn = true, scope = Snapshot.Scope("family", "Family"),
        sharing = sharing, unread = unread, members = members, alerts = alerts,
    )

    val sosFromJordan get() = Snapshot.Alert("a1", "sos", "Jordan", now - MINUTE, "", true)
    val checkInFromSam get() = Snapshot.Alert("a2", "check_in", "Sam", now - 120 * MINUTE, "I'm OK", false)
}
