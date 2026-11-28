package com.careerpilot.careerpilot

import android.content.Intent
import android.content.pm.PackageManager
import android.speech.tts.TextToSpeech
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var faceTracker: FaceTracker? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Camera + face tracking for the live interview (see FaceTracker.kt)
        val tracker = FaceTracker(this, flutterEngine.dartExecutor.binaryMessenger)
        faceTracker = tracker
        flutterEngine.platformViewsController.registry
            .registerViewFactory("careerpilot/camera-preview", CameraPreviewFactory(tracker))

        // Urdu voice: opens Google's "install voice data" screen (or the phone's text-to-speech
        // settings) so the user can download the Urdu voice. Returns false if nothing could open.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "careerpilot/tts").setMethodCallHandler { call, result ->
            if (call.method == "openVoiceSettings") result.success(openVoiceSettings()) else result.notImplemented()
        }
    }

    private fun openVoiceSettings(): Boolean {
        val candidates = listOf(
            Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA).setPackage(GOOGLE_TTS),
            Intent("com.android.settings.TTS_SETTINGS"),
            Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS),
        )
        for (intent in candidates) {
            try {
                startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: Exception) {
                // try the next screen
            }
        }
        return false
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == FaceTracker.CAMERA_REQUEST) {
            faceTracker?.onPermissionResult(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        }
    }

    override fun onDestroy() {
        faceTracker?.stop()
        super.onDestroy()
    }

    companion object {
        const val GOOGLE_TTS = "com.google.android.tts"
    }
}
