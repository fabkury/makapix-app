package club.makapix.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val timelapse = TimelapseEncoder()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Memory stress lab (tools/memlab): the lab flow is reachable ONLY through a launch-intent
        // extra - `adb shell am start -n club.makapix.app/.MainActivity -e memlab "<plan>"` - so it
        // can ride normal builds with no UI entry point. Dart polls this once at startup.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "club.makapix.app/memlab")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "plan" -> result.success(intent?.getStringExtra("memlab"))
                    else -> result.notImplemented()
                }
            }
        // Timelapse MP4 encoder (ADR 0004): I420 frames + explicit PTS from the Dart export
        // isolate, hardware H.264 via MediaCodec, muxed to MP4. See TimelapseEncoder.kt.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "club.makapix.app/timelapse")
            .setMethodCallHandler(timelapse::handle)
        // Zero-Tap Sign-In (Play requirement, April 2027): Android Restore Credentials, so a
        // migrated device signs the user back in silently. Needs an Activity, hence the `this`.
        // See RestoreCredentials.kt and docs/zero-tap-signin/DESIGN.md.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "club.makapix.app/restore_credentials")
            .setMethodCallHandler(RestoreCredentials(this)::handle)
        // OS push (messages/0018-live-updates-push/): the server addresses each message to one
        // of five channels, which must exist before it arrives. See PushChannels.kt.
        PushChannels.ensure(this)
        // The unread badge (lib/club/push/app_badge.dart). Android has no number to set: its
        // launcher dot stands for the notifications in the shade, so a count of zero (the
        // member read the Notifications page) clears those, and any other count does nothing.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "club.makapix.app/badge")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "set" -> {
                        if ((call.arguments as? Int ?: 1) == 0) PushChannels.clearShade(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
