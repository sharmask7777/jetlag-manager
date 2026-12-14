package com.jetlagmanager.jetlag_manager

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        // Task 12 platform channels: monotonic clock (NFR-05) and
        // Keystore-wrapped SQLCipher key custody (NFR-06).
        ClockChannel(this, messenger)
        DbKeyChannel(this, messenger)
    }
}
