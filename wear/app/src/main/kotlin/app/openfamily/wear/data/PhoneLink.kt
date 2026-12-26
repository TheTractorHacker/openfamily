package app.openfamily.wear.data

import android.content.Context
import app.openfamily.wear.logic.Commands
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.Wearable
import com.google.android.gms.wearable.WearableStatusCodes
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext

/** Talks to the paired phone through the Wearable Data Layer. Never throws into the UI. */
class PhoneLink(context: Context) {
    private val app = context.applicationContext

    /** Reads the stored Data Layer item (the service only fires on changes) and the connection state. */
    suspend fun syncNow(): Unit = withContext(Dispatchers.Default) {
        var readable = false
        var found = false
        runCatching {
            val items = Wearable.getDataClient(app).dataItems.await()
            readable = true
            try {
                for (item in items) {
                    if (item.uri.path == Commands.SNAPSHOT_PATH) {
                        found = true
                        val map = DataMapItem.fromDataItem(item).dataMap
                        map.getString("json")?.let { SnapshotRepository.accept(app, it, map.getString("session")) }
                    }
                }
            } finally {
                items.release()
            }
        }
        refreshConnection()
        // The phone deleted the snapshot (sign-out, bridge off) while this watch was away:
        // forget the stored copy, tile and complication data too.
        if (readable && !found && SnapshotRepository.phoneConnected.value) SnapshotRepository.clear(app)
    }

    suspend fun refreshConnection() {
        val connected = runCatching { Wearable.getNodeClient(app).connectedNodes.await().isNotEmpty() }.getOrDefault(false)
        SnapshotRepository.setPhoneConnected(connected)
    }

    /**
     * Hands the command to the phone. False only when it is certain that nothing was sent (no phone connected); an
     * error on the way counts as handed over, because the phone may have it. Delivery is confirmed later by the phone.
     */
    suspend fun send(command: Commands.Built): Boolean {
        val nodes = try {
            Wearable.getNodeClient(app).connectedNodes.await()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            return false
        }
        // Nearby (the paired phone) first; cloud nodes are not used for commands.
        val targets = nodes.filter { it.isNearby }.ifEmpty { nodes }
        var maybe = false
        for (n in targets) {
            try {
                Wearable.getMessageClient(app).sendMessage(n.id, Commands.PATH, command.bytes).await()
                maybe = true
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if ((e as? ApiException)?.statusCode != WearableStatusCodes.TARGET_NODE_NOT_CONNECTED) maybe = true
            }
        }
        return maybe
    }

    /** Asks the phone for an immediate snapshot. */
    suspend fun requestRefresh(): Boolean = send(Commands.build(Commands.Cmd.Refresh))
}
