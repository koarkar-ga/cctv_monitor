package com.hiktpp.hik_tpp_monitor

import android.app.Application
import android.content.Context
import android.graphics.RectF
import android.net.TrafficStats
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.view.GestureDetector
import android.view.MotionEvent
import android.view.SurfaceView
import android.view.View
import hik.common.os.hpnetsdk.HPNetSDK
import hik.common.os.hpnetsdk.Type
import hik.common.os.hpnetsdk.callback.InitCallback
import hik.common.os.hpnetsdk.callback.PlaybackCallback
import hik.common.os.hpnetsdk.callback.PreviewCallback
import hik.common.os.hpnetsdk.error.HPNetError
import hik.common.os.hpnetsdk.player.HPNetPlaybackPlayer
import hik.common.os.hpnetsdk.player.HPNetPreviewPlayer
import hik.common.os.hpnetsdk.player.IPlayer
import hik.common.os.hpnetsdk.player.download.DownloadFileManager
import hik.common.os.hpnetsdk.player.download.DownloadFileResultCallback
import hik.common.os.hpnetsdk.player.param.HPNetPlayerParam
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File
import java.util.Calendar
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

class HpNetSurfaceView(
    context: Context,
    private val viewId: Int,
    private val registry: ConcurrentHashMap<Int, SurfaceView>,
    private val onDispose: (Int) -> Unit,
    private val onSlotEvent: (String, Int) -> Unit,
) : PlatformView {
    private val surfaceView: SurfaceView = SurfaceView(context)

    init {
        registry[viewId] = surfaceView
        val detector = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
            override fun onDown(e: MotionEvent): Boolean = true
            override fun onSingleTapConfirmed(e: MotionEvent): Boolean {
                onSlotEvent("slotClick", viewId)
                return true
            }
            override fun onDoubleTap(e: MotionEvent): Boolean {
                onSlotEvent("slotDoubleClick", viewId)
                return true
            }
        })
        surfaceView.setOnTouchListener { _, event ->
            detector.onTouchEvent(event)
            true
        }
    }

    override fun getView(): View = surfaceView

    override fun dispose() {
        onDispose(viewId)
        registry.remove(viewId)
    }
}

class HpNetSurfaceViewFactory(
    private val registry: ConcurrentHashMap<Int, SurfaceView>,
    private val onDispose: (Int) -> Unit,
    private val onSlotEvent: (String, Int) -> Unit,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val params = args as? Map<*, *>
        val slotId = (params?.get("slotId") as? Number)?.toInt() ?: viewId
        return HpNetSurfaceView(context, slotId, registry, onDispose, onSlotEvent)
    }
}

class HpNetSdkBridge(
    private val application: Application,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    val surfaces = ConcurrentHashMap<Int, SurfaceView>()
    private val previewPlayers = ConcurrentHashMap<Int, HPNetPreviewPlayer>()
    private val playbackPlayers = ConcurrentHashMap<Int, HPNetPlaybackPlayer>()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newCachedThreadPool()
    @Volatile
    private var currentDownloadPath: String = ""
    @Volatile
    private var downloadActive: Boolean = false

    private val methodChannel = MethodChannel(messenger, "hik_tpp/hp_netsdk")
    private val eventChannel = EventChannel(messenger, "hik_tpp/hp_netsdk_events")
    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    fun disposeSlot(slotId: Int) {
        stopLive(slotId)
        stopPlayback(slotId)
    }

    fun disposeAll() {
        stopAll()
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        executor.shutdownNow()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    fun emitSlotEvent(type: String, slotId: Int) {
        emitEvent(mapOf("type" to type, "slotId" to slotId))
    }

    private fun emitEvent(map: Map<String, Any?>) {
        mainHandler.post { eventSink?.success(map) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> {
                val areaDomain = call.argument<String>("areaDomain") ?: ""
                val accessToken = call.argument<String>("accessToken") ?: ""
                val appKey = call.argument<String>("appKey") ?: ""
                if (areaDomain.isEmpty() || accessToken.isEmpty() || appKey.isEmpty()) {
                    result.error("INVALID_ARGS", "areaDomain, accessToken, and appKey are required", null)
                    return
                }
                HPNetSDK.initWithAreaDomain(
                    application,
                    areaDomain,
                    accessToken,
                    appKey,
                    object : InitCallback {
                        override fun onInitSuccess() {
                            mainHandler.post { result.success(mapOf("ok" to true, "version" to HPNetSDK.getSDKVersion())) }
                        }

                        override fun onInitFail(error: HPNetError) {
                            mainHandler.post {
                                result.error("INIT_FAILED", "${error.code}: ${error.message}", null)
                            }
                        }
                    },
                )
            }

            "getVersion" -> {
                result.success(HPNetSDK.getSDKVersion())
            }

            "getRxBytes" -> {
                val uidBytes = TrafficStats.getUidRxBytes(Process.myUid())
                val total = if (uidBytes >= 0) uidBytes else TrafficStats.getTotalRxBytes()
                result.success(if (total >= 0) total else 0L)
            }

            "startLive" -> {
                val slotId = call.argument<Int>("slotId") ?: 0
                val serial = call.argument<String>("deviceSerial") ?: ""
                val channelNo = call.argument<Int>("channelNo") ?: 1
                val streamType = call.argument<Int>("streamType") ?: Type.STREAM_LOW
                val safeKey = call.argument<String>("safeKey")

                val surface = surfaces[slotId]
                if (surface == null) {
                    result.error("NO_SURFACE", "SurfaceView for slot $slotId is not mounted", null)
                    return
                }
                stopLive(slotId)
                stopPlayback(slotId)

                val param = HPNetPlayerParam(serial, channelNo, surface)
                val player = HPNetSDK.createPreviewPlayer(param, object : PreviewCallback {
                    override fun didReceivedMessage(player: IPlayer, messageCode: Int) {
                        emitEvent(mapOf(
                            "type" to "message",
                            "mode" to "live",
                            "slotId" to slotId,
                            "code" to messageCode,
                        ))
                    }

                    override fun didOperateFail(player: IPlayer, operateType: Int, error: HPNetError) {
                        emitEvent(mapOf(
                            "type" to "error",
                            "mode" to "live",
                            "slotId" to slotId,
                            "operateType" to operateType,
                            "code" to error.code,
                            "message" to error.message,
                        ))
                    }

                    override fun getRecordFilePath(player: IPlayer): String {
                        val dir = File(application.cacheDir, "records").apply { mkdirs() }
                        return File(dir, "live_${serial}_ch${channelNo}_${System.currentTimeMillis()}.mp4").absolutePath
                    }

                    override fun getFreeDiskSpace(player: IPlayer): Long {
                        return application.cacheDir.usableSpace
                    }
                })
                if (player == null) {
                    result.error("CREATE_FAILED", "createPreviewPlayer returned null", null)
                    return
                }
                previewPlayers[slotId] = player
                val mappedStream = when (streamType) {
                    0 -> Type.STREAM_HIGH
                    1 -> Type.STREAM_MID
                    else -> Type.STREAM_LOW
                }
                player.startRealPlay(mappedStream, safeKey ?: "")
                result.success(true)
            }

            "stopLive" -> {
                val slotId = call.argument<Int>("slotId") ?: 0
                stopLive(slotId)
                result.success(true)
            }

            "searchRecordings" -> {
                val slotId = call.argument<Int>("slotId") ?: 0
                val serial = call.argument<String>("deviceSerial") ?: ""
                val channelNo = call.argument<Int>("channelNo") ?: 1
                val startMs = (call.argument<Number>("startMs") ?: 0L).toLong()
                val endMs = (call.argument<Number>("endMs") ?: 0L).toLong()

                val surface = surfaces[slotId] ?: SurfaceView(application)
                val param = HPNetPlayerParam(serial, channelNo, surface)
                val tempPlayer = HPNetSDK.createPlaybackPlayer(param, object : PlaybackCallback {
                    override fun didReceivedMessage(player: IPlayer, messageCode: Int) {}
                    override fun didOperateFail(player: IPlayer, operateType: Int, error: HPNetError) {}
                    override fun getRecordFilePath(player: IPlayer): String = ""
                    override fun getFreeDiskSpace(player: IPlayer): Long = application.cacheDir.usableSpace
                })
                if (tempPlayer == null) {
                    result.error("CREATE_FAILED", "createPlaybackPlayer returned null", null)
                    return
                }
                executor.execute {
                    try {
                        val startCal = Calendar.getInstance().apply { timeInMillis = startMs }
                        val endCal = Calendar.getInstance().apply { timeInMillis = endMs }
                        val files = tempPlayer.searchRecordFile(startCal, endCal)
                        val mapped = files.map { f ->
                            mapOf(
                                "startMs" to f.startTime.timeInMillis,
                                "endMs" to f.endTime.timeInMillis,
                                "type" to f.type,
                            )
                        }
                        tempPlayer.recycle()
                        mainHandler.post { result.success(mapped) }
                    } catch (e: Exception) {
                        tempPlayer.recycle()
                        mainHandler.post { result.error("SEARCH_FAILED", e.message ?: e.toString(), null) }
                    }
                }
            }

            "startPlayback" -> {
                val slotId = call.argument<Int>("slotId") ?: 0
                val serial = call.argument<String>("deviceSerial") ?: ""
                val channelNo = call.argument<Int>("channelNo") ?: 1
                val startMs = (call.argument<Number>("startMs") ?: 0L).toLong()
                val endMs = (call.argument<Number>("endMs") ?: 0L).toLong()
                val safeKey = call.argument<String>("safeKey")

                val surface = surfaces[slotId]
                if (surface == null) {
                    result.error("NO_SURFACE", "SurfaceView for slot $slotId is not mounted", null)
                    return
                }
                stopLive(slotId)
                stopPlayback(slotId)

                val param = HPNetPlayerParam(serial, channelNo, surface)
                val player = HPNetSDK.createPlaybackPlayer(param, object : PlaybackCallback {
                    override fun didReceivedMessage(player: IPlayer, messageCode: Int) {
                        emitEvent(mapOf(
                            "type" to "message",
                            "mode" to "playback",
                            "slotId" to slotId,
                            "code" to messageCode,
                        ))
                    }

                    override fun didOperateFail(player: IPlayer, operateType: Int, error: HPNetError) {
                        emitEvent(mapOf(
                            "type" to "error",
                            "mode" to "playback",
                            "slotId" to slotId,
                            "operateType" to operateType,
                            "code" to error.code,
                            "message" to error.message,
                        ))
                    }

                    override fun getRecordFilePath(player: IPlayer): String {
                        val dir = File(application.cacheDir, "records").apply { mkdirs() }
                        return File(dir, "pb_${serial}_ch${channelNo}_${System.currentTimeMillis()}.mp4").absolutePath
                    }

                    override fun getFreeDiskSpace(player: IPlayer): Long {
                        return application.cacheDir.usableSpace
                    }
                })
                if (player == null) {
                    result.error("CREATE_FAILED", "createPlaybackPlayer returned null", null)
                    return
                }
                playbackPlayers[slotId] = player
                val startCal = Calendar.getInstance().apply { timeInMillis = startMs }
                val endCal = Calendar.getInstance().apply { timeInMillis = endMs }
                player.startPlayback(startCal, endCal, safeKey ?: "")
                result.success(true)
            }

            "stopPlayback" -> {
                val slotId = call.argument<Int>("slotId") ?: 0
                stopPlayback(slotId)
                result.success(true)
            }

            "pausePlayback" -> {
                val slotId = call.argument<Int>("slotId") ?: 0
                playbackPlayers[slotId]?.pausePlayback()
                result.success(true)
            }

            "resumePlayback" -> {
                val slotId = call.argument<Int>("slotId") ?: 0
                playbackPlayers[slotId]?.resumePlayback()
                result.success(true)
            }

            "setPlaybackSpeed" -> {
                val slotId = call.argument<Int>("slotId") ?: 0
                val speed = call.argument<Int>("speed") ?: 1
                val mapped = when (speed) {
                    2 -> Type.PLAYBACK_SPEED_2
                    4 -> Type.PLAYBACK_SPEED_4
                    8 -> Type.PLAYBACK_SPEED_8
                    -2 -> Type.PLAYBACK_SPEED_1_2
                    -4 -> Type.PLAYBACK_SPEED_1_4
                    -8 -> Type.PLAYBACK_SPEED_1_8
                    else -> Type.PLAYBACK_SPEED_1
                }
                playbackPlayers[slotId]?.setPlaybackSpeed(mapped)
                result.success(true)
            }

            "openSound" -> {
                val slotId = call.argument<Int>("slotId") ?: 0
                val ok = previewPlayers[slotId]?.openPlaySound()
                    ?: playbackPlayers[slotId]?.openPlaySound()
                    ?: false
                result.success(ok)
            }

            "closeSound" -> {
                val slotId = call.argument<Int>("slotId") ?: 0
                val ok = previewPlayers[slotId]?.closePlaySound()
                    ?: playbackPlayers[slotId]?.closePlaySound()
                    ?: false
                result.success(ok)
            }

            "capture" -> {
                val slotId = call.argument<Int>("slotId") ?: 0
                val dir = File(application.getExternalFilesDir(null) ?: application.cacheDir, "snapshots")
                    .apply { mkdirs() }
                val path = File(dir, "snap_${slotId}_${System.currentTimeMillis()}.jpg").absolutePath
                val ok = previewPlayers[slotId]?.capturePicture(path)
                    ?: playbackPlayers[slotId]?.capturePicture(path)
                    ?: false
                result.success(if (ok) path else null)
            }

            "zoomPlayback" -> {
                val slotId = call.argument<Int>("slotId") ?: 100
                val factor = (call.argument<Number>("factor") ?: 1).toFloat()
                val player: IPlayer? = playbackPlayers[slotId] ?: previewPlayers[slotId]
                val ok = if (player == null) {
                    false
                } else if (factor <= 1.0f) {
                    player.closeElectricZoom()
                } else {
                    val half = 0.5f / factor
                    player.electricZoom(
                        RectF(0f, 0f, 1f, 1f),
                        RectF(0.5f - half, 0.5f - half, 0.5f + half, 0.5f + half),
                    )
                }
                result.success(ok)
            }

            "downloadClip" -> {
                val serial = call.argument<String>("deviceSerial") ?: ""
                val ch = call.argument<Int>("channelNo") ?: 1
                val startMs = (call.argument<Number>("startMs") ?: 0L).toLong()
                val endMs = (call.argument<Number>("endMs") ?: 0L).toLong()
                val safeKey = call.argument<String>("safeKey") ?: ""
                val baseDir = application.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
                    ?: application.cacheDir
                val outDir = File(baseDir, "hik_clips").apply { mkdirs() }
                val filePath = File(outDir, "clip_${serial}_ch${ch}_${System.currentTimeMillis()}.mp4").absolutePath
                currentDownloadPath = filePath
                downloadActive = true
                val startCal = Calendar.getInstance().apply { timeInMillis = startMs }
                val endCal = Calendar.getInstance().apply { timeInMillis = endMs }
                DownloadFileManager.startDownloadFile(
                    serial,
                    ch,
                    safeKey,
                    startCal,
                    endCal,
                    filePath,
                    object : DownloadFileResultCallback {
                        override fun onSuccess(downloadFilePath: String) {
                            downloadActive = false
                            mainHandler.post { result.success(downloadFilePath) }
                        }

                        override fun onError(errorCode: String) {
                            downloadActive = false
                            mainHandler.post { result.error("DOWNLOAD_FAILED", "Error code: $errorCode", null) }
                        }
                    },
                )
            }

            "getDownloadProgress" -> {
                val f = if (currentDownloadPath.isNotEmpty()) File(currentDownloadPath) else null
                val bytes = if (f != null && f.exists()) f.length() else 0L
                result.success(mapOf("bytes" to bytes, "active" to downloadActive))
            }

            "stopDownload" -> {
                downloadActive = false
                try { DownloadFileManager.stopDownloadFile() } catch (_: Exception) {}
                result.success(true)
            }

            "stopAll" -> {
                stopAll()
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }

    private fun stopLive(slotId: Int) {
        previewPlayers.remove(slotId)?.let {
            try {
                it.stopRealPlay()
                it.recycle()
            } catch (_: Exception) {}
        }
    }

    private fun stopPlayback(slotId: Int) {
        playbackPlayers.remove(slotId)?.let {
            try {
                it.stopPlayback()
                it.recycle()
            } catch (_: Exception) {}
        }
    }

    private fun stopAll() {
        previewPlayers.keys.toList().forEach { stopLive(it) }
        playbackPlayers.keys.toList().forEach { stopPlayback(it) }
    }
}
