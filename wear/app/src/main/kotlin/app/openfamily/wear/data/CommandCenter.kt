package app.openfamily.wear.data

import android.content.Context
import android.media.AudioAttributes
import android.os.PowerManager
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import app.openfamily.wear.logic.CommandStatus
import app.openfamily.wear.logic.CommandTracker
import app.openfamily.wear.logic.Commands
import app.openfamily.wear.logic.SosFlow
import app.openfamily.wear.logic.SosMemory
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
    }, memory = StoredSos(app))

    companion object {
        private const val WAKE_LIMIT_MS = 40_000L
        /** Three long pulses: pause, on, pause, on... in ms. */
        private val SOS_FAILED = longArrayOf(0, 500, 250, 500, 250, 500)
        @Volatile private var instance: CommandCenter? = null

        fun get(context: Context): CommandCenter =
            instance ?: synchronized(this) { instance ?: CommandCenter(context.applicationContext).also { instance = it } }
    }
}

/** An open SOS in app-private storage: one small file, read once when the process first needs the SOS. */
private class StoredSos(app: Context) : SosMemory {
    private val prefs by lazy { app.getSharedPreferences("orbitly_sos", Context.MODE_PRIVATE) }

    override fun read(): CommandStatus? {
        val reason = prefs.getString("reason", null)
        val flag = prefs.getBoolean("flag", false)
        return when (prefs.getString("kind", null)) {
            NOT_SENT -> CommandStatus.NotSent(Commands.Cmd.Sos, reason, earlierSent = flag)
            NO_ANSWER -> CommandStatus.NoAnswer(Commands.Cmd.Sos, reason, tooSoon = flag)
            else -> null
        }
    }

    override fun write(open: CommandStatus?) {
        val e = prefs.edit().clear()
        when (open) {
            is CommandStatus.NotSent -> e.putString("kind", NOT_SENT).putString("reason", open.reason).putBoolean("flag", open.earlierSent)
            is CommandStatus.NoAnswer -> e.putString("kind", NO_ANSWER).putString("reason", open.reason).putBoolean("flag", open.tooSoon)
            else -> Unit
        }
        e.apply()
    }

    private companion object {
        const val NOT_SENT = "not_sent"
        const val NO_ANSWER = "no_answer"
    }
}
