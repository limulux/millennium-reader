package com.paperreader.paper_book_reader

import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Flutter 的 HardwareKeyboard 回调返回 true 并不能阻止 Android 系统音量条：
    // 系统在原生层就把音量键处理掉了。所以「音量键翻页」打开且阅读页在最上层时，
    // 由 dispatchKeyEvent 在原生层吞掉 VOLUME_DOWN / VOLUME_UP，再经 MethodChannel
    // 通知 ReaderScreen 翻页；其余时候（书架 / 设置浮层 / 开关关闭 / 退出阅读页）
    // 走 super，音量键保持系统默认行为。
    private var volumeKeyPagingEnabled = false
    private var volumeKeyChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        volumeKeyChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "paper_book_reader/volume_keys",
        )
        volumeKeyChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setEnabled" -> {
                    volumeKeyPagingEnabled = (call.arguments as? Boolean) ?: false
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val keyCode = event.keyCode
        val isVolumeKey = keyCode == KeyEvent.KEYCODE_VOLUME_DOWN ||
            keyCode == KeyEvent.KEYCODE_VOLUME_UP
        if (!volumeKeyPagingEnabled || !isVolumeKey) {
            return super.dispatchKeyEvent(event)
        }
        // 音量下 = 下一页，音量上 = 上一页；方向在 Dart 侧映射。
        val direction = if (keyCode == KeyEvent.KEYCODE_VOLUME_DOWN) "next" else "previous"
        when (event.action) {
            KeyEvent.ACTION_DOWN -> {
                // 长按会连发 repeatCount > 0 的 ACTION_DOWN：只报 repeat，Dart 只消费不翻页。
                val action = if (event.repeatCount == 0) "down" else "repeat"
                sendVolumeKey(action, direction)
            }
            KeyEvent.ACTION_UP -> sendVolumeKey("up", direction)
            else -> { /* ACTION_MULTIPLE：只吞掉，不翻页 */ }
        }
        // 按下 / 重复 / 抬起都消费，系统音量条不会跟着弹出来。
        return true
    }

    private fun sendVolumeKey(action: String, direction: String) {
        volumeKeyChannel?.invokeMethod(
            "volumeKey",
            mapOf("action" to action, "direction" to direction),
        )
    }
}
