package com.example.fm1_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import android.content.Intent

class MainActivity : FlutterActivity() {
    private var render: RenderBridge? = null
    private var audio: AudioBridge? = null
    private var delivery: DeliveryBridge? = null
    private var midi: MidiBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        render = RenderBridge(this, messenger)
        audio = AudioBridge(this, messenger)
        delivery = DeliveryBridge(this, messenger)
        midi = MidiBridge(this, messenger)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (delivery?.onActivityResult(requestCode, resultCode, data) != true) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        audio?.dispose()
        render?.dispose()
        midi?.dispose()
        delivery?.dispose()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
