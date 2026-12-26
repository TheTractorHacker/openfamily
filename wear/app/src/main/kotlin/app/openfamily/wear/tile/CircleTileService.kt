package app.openfamily.wear.tile

import androidx.concurrent.futures.CallbackToFutureAdapter
import androidx.wear.protolayout.DeviceParametersBuilders.DeviceParameters
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.protolayout.TimelineBuilders
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders
import androidx.wear.tiles.TileService
import app.openfamily.wear.data.LastLocation
import app.openfamily.wear.data.SnapshotRepository
import app.openfamily.wear.logic.Geo
import app.openfamily.wear.logic.Surfaces
import com.google.common.util.concurrent.ListenableFuture

/**
 * "Circle" tile: the people nearest to you (or most recently seen, when the
 * watch has no location). Redrawn only when the phone sends a new snapshot.
 */
class CircleTileService : TileService() {
    override fun onTileRequest(requestParams: RequestBuilders.TileRequest): ListenableFuture<TileBuilders.Tile> =
        // The system calls this on the main thread; the first call reads disk and parses JSON, so do it elsewhere.
        CallbackToFutureAdapter.getFuture { c ->
            worker.execute { try { c.set(buildTile(requestParams.deviceConfiguration)) } catch (t: Throwable) { c.setException(t) } }
            "orbitly-tile"
        }

    private fun buildTile(device: DeviceParameters): TileBuilders.Tile {
        SnapshotRepository.restore(this)
        val content = Surfaces.tile(SnapshotRepository.snapshot.value, LastLocation.get(this), System.currentTimeMillis(), Geo.usesMetric())
        return TileBuilders.Tile.Builder()
            .setResourcesVersion(CircleTileLayout.RES_VERSION)
            .setTileTimeline(TimelineBuilders.Timeline.fromLayoutElement(CircleTileLayout(packageName, device).build(content)))
            // Content is pushed by the phone; the tile never refreshes on a timer.
            .setFreshnessIntervalMillis(0)
            .build()
    }

    override fun onTileResourcesRequest(requestParams: RequestBuilders.ResourcesRequest): ListenableFuture<ResourceBuilders.Resources> =
        CallbackToFutureAdapter.getFuture { c -> c.set(CircleTileLayout.resources()); "orbitly-res" }

    private companion object {
        val worker: java.util.concurrent.Executor by lazy { java.util.concurrent.Executors.newSingleThreadExecutor() }
    }
}
