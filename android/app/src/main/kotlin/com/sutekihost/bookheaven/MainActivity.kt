package com.sutekihost.bookheaven

import android.content.Intent
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

/**
 * AudioServiceActivity keeps one cached FlutterEngine alive for the whole process,
 * so Dart (playback, the generation scheduler) keeps running after the activity is
 * closed while GenerationService or AudioService hold the process in the foreground.
 */
class MainActivity : AudioServiceActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        NativeBridge.attach(this, flutterEngine)
        NativeBridge.handleIntent(this, intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        NativeBridge.handleIntent(this, intent)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!NativeBridge.onActivityResult(this, requestCode, resultCode, data)) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        NativeBridge.onPermissionsResult(requestCode, grantResults)
    }

    override fun onResume() {
        super.onResume()
        NativeBridge.onResume(this)
    }

    override fun onDestroy() {
        NativeBridge.detach(this)
        super.onDestroy()
    }
}
