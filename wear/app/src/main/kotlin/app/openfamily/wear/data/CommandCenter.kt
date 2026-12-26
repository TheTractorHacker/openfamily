package app.openfamily.wear.data

import android.content.Context
import android.media.AudioAttributes
import android.os.PowerManager
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import app.openfamily.wear.logic.CommandTracker
import app.openfamily.wear.logic.SosFlow
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

/**
 * What the user sent, and the SOS. One for the process: closing the app must not stop an SOS that is on its way, nor
 * make the watch forget that an earlier one may have gone out.
 */
class CommandCenter private constructor(app: Context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val link = PhoneLink(app)
    private val wakeLock by lazy {
        app.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "orbitly:sos").apply { setReferenceCounted(false) }
    }

    /** Each kind of command with its own status (see [CommandTracker]). */
    val commands = CommandTracker(scope, SnapshotRepository.answers) { link.send(it) }

    val sos = SosFlow(scope, commands, SystemClock::elapsedRealtime, stayAwake = { on ->
        // The only wake lock of the app. The limit is a safety net: countdown and answer take 25 s at most.
        if (on) wakeLock.acquire(WAKE_LIMIT_MS) else if (wakeLock.isHeld) wakeLock.release()
    }, alarm = {
        // As an alarm: other vibrations of an app that is not on screen are dropped by the system.
        val asAlarm = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
        app.getSystemService(Vibrator::class.java)?.vibrate(VibrationEffect.createWaveform(SOS_FAILED, -1), asAlarm)
    })

    companion object {
        private const val WAKE_LIMIT_MS = 40_000L
        /** Three long pulses: pause, on, pause, on... in ms. */
        private val SOS_FAILED = longArrayOf(0, 500, 250, 500, 250, 500)
        @Volatile private var instance: CommandCenter? = null

        fun get(context: Context): CommandCenter =
            instance ?: synchronized(this) { instance ?: CommandCenter(context.applicationContext).also { instance = it } }
    }
}
