package com.paperreader.paper_book_reader

import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.AudioAttributes
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {
    // —— 音量键翻页（原有）——
    // Flutter 的 HardwareKeyboard 回调返回 true 并不能阻止 Android 系统音量条：
    // 系统在原生层就把音量键处理掉了。所以「音量键翻页」打开且阅读页在最上层时，
    // 由 dispatchKeyEvent 在原生层吞掉 VOLUME_DOWN / VOLUME_UP，再经 MethodChannel
    // 通知 ReaderScreen 翻页；其余时候（书架 / 设置浮层 / 开关关闭 / 退出阅读页）
    // 走 super，音量键保持系统默认行为。
    private var volumeKeyPagingEnabled = false
    private var volumeKeyChannel: MethodChannel? = null

    // —— 听书：系统 TextToSpeech 封装（paper_book_reader/tts）——
    // 按商业听书 App 的常见做法接系统 TTS：枚举系统语音引擎与中文音色、按句
    // 合成（QUEUE_FLUSH + utteranceId 回调）、设置音高/语速/音量，用媒体用途的
    // AudioAttributes 让音量键调的是媒体音量；失败时给出可读原因，并可跳系统
    // 「文字转语音」设置页安装中文语音包。
    private var ttsChannel: MethodChannel? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var pendingInitResult: MethodChannel.Result? = null
    private var pendingInitEngine: String? = null
    private var activityDestroyed = false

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
        ttsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "paper_book_reader/tts",
        )
        ttsChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "init" -> {
                    val engineId = asStringMap(call.arguments)["engineId"] as? String
                    initTts(engineId, result)
                }
                "speak" -> speakTts(asStringMap(call.arguments), result)
                "enqueue" ->
                    speakTts(asStringMap(call.arguments), result, queueAdd = true)
                "stop" -> {
                    try {
                        tts?.stop()
                    } catch (_: Throwable) {
                    }
                    result.success(null)
                }
                "openSettings" -> result.success(openTtsSettings())
                else -> result.notImplemented()
            }
        }
    }

    private fun asStringMap(raw: Any?): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        val map = raw as? Map<*, *> ?: return out
        for ((k, v) in map) {
            if (k is String) out[k] = v
        }
        return out
    }

    private fun releaseTts() {
        ttsReady = false
        val old = tts
        tts = null
        if (old != null) {
            try {
                old.stop()
            } catch (_: Throwable) {
            }
            try {
                old.shutdown()
            } catch (_: Throwable) {
            }
        }
    }

    private fun initTts(engineId: String?, result: MethodChannel.Result) {
        // 新的初始化请求顶掉还没回来的旧请求，保证每个 result 只回调一次。
        pendingInitResult?.success(unavailableSnapshot("语音引擎初始化被新的请求取消"))
        pendingInitResult = null
        releaseTts()
        pendingInitResult = result
        pendingInitEngine = engineId

        val listener = TextToSpeech.OnInitListener { status ->
            if (activityDestroyed) return@OnInitListener
            val pending = pendingInitResult
            pendingInitResult = null
            if (pending == null) {
                releaseTts()
                return@OnInitListener
            }
            val engine = tts
            if (status != TextToSpeech.SUCCESS || engine == null) {
                releaseTts()
                pending.success(unavailableSnapshot("系统语音引擎初始化失败（错误码 $status）"))
                return@OnInitListener
            }
            try {
                engine.setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
            } catch (_: Throwable) {
            }
            engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(utteranceId: String?) {
                    sendTtsEvent(utteranceId, "start", null)
                }

                override fun onDone(utteranceId: String?) {
                    sendTtsEvent(utteranceId, "complete", null)
                }

                @Deprecated("Deprecated in Java")
                override fun onError(utteranceId: String?) {
                    sendTtsEvent(utteranceId, "error", "系统语音合成失败")
                }

                override fun onError(utteranceId: String?, errorCode: Int) {
                    sendTtsEvent(utteranceId, "error", "系统语音合成失败（错误码 $errorCode）")
                }

                override fun onStop(utteranceId: String?, interrupted: Boolean) {
                    sendTtsEvent(utteranceId, "stopped", null)
                }
            })
            ttsReady = true
            pending.success(buildSnapshot(engine, pendingInitEngine))
        }

        try {
            tts = if (engineId.isNullOrEmpty()) {
                TextToSpeech(this, listener)
            } else {
                TextToSpeech(this, listener, engineId)
            }
        } catch (e: Throwable) {
            val pending = pendingInitResult
            pendingInitResult = null
            releaseTts()
            pending?.success(
                unavailableSnapshot("无法启动系统语音引擎：${e.message ?: e.javaClass.simpleName}"),
            )
        }
    }

    private fun unavailableSnapshot(message: String): Map<String, Any?> =
        mapOf("availability" to "unavailable", "message" to message)

    private fun buildSnapshot(engine: TextToSpeech, requestedEngine: String?): Map<String, Any?> {
        val engines = ArrayList<Map<String, Any?>>()
        try {
            for (info in engine.engines) {
                val id = info.name ?: continue
                val label = info.label?.takeIf { it.isNotBlank() } ?: id
                engines.add(mapOf("id" to id, "label" to label))
            }
        } catch (_: Throwable) {
        }

        var zhAvailable = false
        try {
            val lang = engine.setLanguage(Locale.SIMPLIFIED_CHINESE)
            if (lang >= TextToSpeech.LANG_AVAILABLE) zhAvailable = true
        } catch (_: Throwable) {
        }

        val voices = ArrayList<Map<String, Any?>>()
        try {
            val all = engine.voices
            if (all != null) {
                for (v in all) {
                    val locale = v.locale ?: continue
                    val lang = locale.language?.lowercase() ?: continue
                    if (lang == "zh" || lang == "yue" || lang == "cmn") {
                        zhAvailable = true
                        voices.add(
                            mapOf(
                                "id" to v.name,
                                "name" to (v.name ?: ""),
                                "locale" to locale.toLanguageTag(),
                                "network" to v.isNetworkConnectionRequired,
                            ),
                        )
                    }
                }
            }
        } catch (_: Throwable) {
        }
        // 本地语音优先：离线可用，断网不会突然读不出来。
        voices.sortWith(
            compareBy(
                { if (it["network"] == true) 1 else 0 },
                { it["name"] as? String ?: "" },
            ),
        )

        val data = HashMap<String, Any?>()
        data["engineId"] = requestedEngine ?: ""
        data["engines"] = engines
        data["voices"] = voices
        if (zhAvailable || voices.isNotEmpty()) {
            data["availability"] = "ready"
        } else {
            data["availability"] = "missingChineseVoice"
            data["message"] = "没有找到中文语音包，请到系统「文字转语音」设置里安装或启用中文语音"
        }
        return data
    }

    private fun speakTts(
        args: Map<String, Any?>,
        result: MethodChannel.Result,
        queueAdd: Boolean = false,
    ) {
        val engine = tts
        if (engine == null || !ttsReady) {
            result.error("not_ready", "系统语音引擎尚未就绪", null)
            return
        }
        val id = args["id"] as? String ?: ""
        val text = args["text"] as? String ?: ""
        if (id.isEmpty() || text.isBlank()) {
            result.success(false)
            return
        }
        val pitch = ((args["pitch"] as? Number)?.toFloat() ?: 1f).coerceIn(0.5f, 2.0f)
        val rate = ((args["rate"] as? Number)?.toFloat() ?: 1f).coerceIn(0.5f, 2.0f)
        val volume = ((args["volume"] as? Number)?.toFloat() ?: 1f).coerceIn(0f, 1f)
        engine.setPitch(pitch)
        engine.setSpeechRate(rate)
        val voiceId = args["voice"] as? String
        if (!voiceId.isNullOrEmpty()) {
            try {
                val match = engine.voices?.firstOrNull { it.name == voiceId }
                if (match != null) engine.setVoice(match)
            } catch (_: Throwable) {
            }
        }
        val params = Bundle().apply {
            putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, volume)
        }
        val mode = if (queueAdd) TextToSpeech.QUEUE_ADD else TextToSpeech.QUEUE_FLUSH
        val status = try {
            engine.speak(text, mode, params, id)
        } catch (e: Throwable) {
            result.error("speak_failed", "系统语音合成调用失败：${e.message}", null)
            return
        }
        result.success(status == TextToSpeech.SUCCESS)
    }

    private fun sendTtsEvent(utteranceId: String?, type: String, message: String?) {
        if (utteranceId.isNullOrEmpty()) return
        val payload = HashMap<String, Any?>()
        payload["id"] = utteranceId
        payload["type"] = type
        if (message != null) payload["message"] = message
        // TTS 回调来自 binder 线程，MethodChannel 必须在主线程调用。
        runOnUiThread {
            if (!activityDestroyed) {
                ttsChannel?.invokeMethod("event", payload)
            }
        }
    }

    private fun openTtsSettings(): Boolean {
        val candidates = listOf(
            Intent("com.android.settings.TTS_SETTINGS"),
            Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA),
        )
        for (intent in candidates) {
            try {
                startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
            } catch (_: SecurityException) {
            } catch (_: Throwable) {
            }
        }
        return false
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

    override fun onDestroy() {
        activityDestroyed = true
        val pending = pendingInitResult
        pendingInitResult = null
        pending?.success(unavailableSnapshot("页面已关闭"))
        releaseTts()
        ttsChannel?.setMethodCallHandler(null)
        ttsChannel = null
        super.onDestroy()
    }

    private fun sendVolumeKey(action: String, direction: String) {
        volumeKeyChannel?.invokeMethod(
            "volumeKey",
            mapOf("action" to action, "direction" to direction),
        )
    }
}
