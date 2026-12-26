package app.openfamily.wear.data

import android.content.Context
import android.os.PowerManager
import android.os.SystemClock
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

    val sos = SosFlow(scope, commands, SystemClock::elapsedRealtime) { on ->
        // The only wake lock of the app. The limit is a safety net: countdown and answer take 25 s at most.
        if (on) wakeLock.acquire(WAKE_LIMIT_MS) else if (wakeLock.isHeld) wakeLock.release()
    }

    companion object {
        private const val WAKE_LIMIT_MS = 40_000L
        @Volatile private var instance: CommandCenter? = null

        fun get(context: Context): CommandCenter =
            instance ?: synchronized(this) { instance ?: CommandCenter(context.applicationContext).also { instance = it } }
    }
}
