package com.example.meeting_ai

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var processingChannel: MethodChannel
    private lateinit var quickSettingsChannel: MethodChannel
    private var pendingStartResult: MethodChannel.Result? = null
    private var quickStartPending = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        quickSettingsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "meeting_ai/quick_settings"
        )
        quickStartPending = quickStartPending ||
            intent?.action == RecordingTileService.ACTION_START_RECORDING
        quickSettingsChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeStartRecording" -> {
                    result.success(quickStartPending)
                    quickStartPending = false
                }
                "ackStartRecording" -> {
                    quickStartPending = false
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        processingChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "meeting_ai/background_processing"
        )
        processingChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> requestPermissionAndStart(result)
                "update" -> {
                    ProcessingForegroundService.update(
                        this,
                        call.argument<String>("status") ?: "Создаю конспект"
                    )
                    result.success(null)
                }
                "complete" -> {
                    ProcessingForegroundService.finish(
                        this,
                        call.argument<String>("title")
                    )
                    result.success(null)
                }
                "fail" -> {
                    ProcessingForegroundService.fail(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action != RecordingTileService.ACTION_START_RECORDING) return

        quickStartPending = true
        if (::quickSettingsChannel.isInitialized) {
            quickSettingsChannel.invokeMethod("startRecording", null)
        }
    }

    private fun requestPermissionAndStart(result: MethodChannel.Result) {
        if (
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            pendingStartResult = result
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                NOTIFICATION_PERMISSION_REQUEST
            )
            return
        }

        startProcessingService()
        result.success(true)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != NOTIFICATION_PERMISSION_REQUEST) return

        val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        startProcessingService()
        pendingStartResult?.success(granted)
        pendingStartResult = null
    }

    private fun startProcessingService() {
        val intent = Intent(this, ProcessingForegroundService::class.java).apply {
            action = ProcessingForegroundService.ACTION_START
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    companion object {
        private const val NOTIFICATION_PERMISSION_REQUEST = 701
    }
}
