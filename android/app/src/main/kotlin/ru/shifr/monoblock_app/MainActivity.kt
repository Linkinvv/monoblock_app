package ru.shifr.monoblock_app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {

    private var usb: UsbSerialBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val bridge = UsbSerialBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        bridge.register()
        usb = bridge
    }

    override fun onDestroy() {
        usb = null
        super.onDestroy()
    }
}