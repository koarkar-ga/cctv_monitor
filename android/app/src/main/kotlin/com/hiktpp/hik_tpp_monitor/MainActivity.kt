package com.hiktpp.hik_tpp_monitor

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var hpBridge: HpNetSdkBridge? = null
    private var updaterBridge: AppUpdaterBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val bridge = HpNetSdkBridge(application, messenger)
        hpBridge = bridge
        updaterBridge = AppUpdaterBridge(this, messenger)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "hik_tpp/hp_surface_view",
            HpNetSurfaceViewFactory(
                bridge.surfaces,
                { slotId -> bridge.disposeSlot(slotId) },
                { type, slotId -> bridge.emitSlotEvent(type, slotId) },
            ),
        )
    }

    override fun onDestroy() {
        hpBridge?.disposeAll()
        hpBridge = null
        updaterBridge?.dispose()
        updaterBridge = null
        super.onDestroy()
    }
}
