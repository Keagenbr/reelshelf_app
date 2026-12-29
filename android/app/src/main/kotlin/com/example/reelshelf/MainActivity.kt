package com.example.reelshelf

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    // Connects the torrent engine (TorrentBridge.kt) to the Dart side once Flutter is ready.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DiagBridge.register(flutterEngine.dartExecutor.binaryMessenger, applicationContext)
        TorrentBridge.register(flutterEngine.dartExecutor.binaryMessenger, applicationContext.filesDir)
    }
}
