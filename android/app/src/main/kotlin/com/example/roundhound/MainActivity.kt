package com.example.roundhound

import android.media.MediaActionSound
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var shutter: MediaActionSound? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val sound = MediaActionSound()
        sound.load(MediaActionSound.SHUTTER_CLICK)
        shutter = sound
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "shapeify/capture_feedback")
            .setMethodCallHandler { call, result ->
                if (call.method == "shutter") {
                    shutter?.play(MediaActionSound.SHUTTER_CLICK)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "shapeify/capture_feedback")
            .setMethodCallHandler(null)
        shutter?.release()
        shutter = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
