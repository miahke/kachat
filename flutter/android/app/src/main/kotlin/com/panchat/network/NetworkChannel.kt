// SPDX-License-Identifier: AGPL-3.0-only
package com.panchat.network

import android.app.Activity
import com.bitchat.android.net.bridge.BridgeValidationException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class NetworkChannel(activity: Activity, messenger: BinaryMessenger) {
    private val engine = NetworkEngine.get(activity.applicationContext)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val channel = MethodChannel(messenger, "app.panchat/network")
    private val pending = mutableSetOf<MethodChannel.Result>()

    fun close() {
        channel.setMethodCallHandler(null)
        pending.toList().forEach { runCatching { it.error("NETWORK_CANCELLED", "Операция прервана.", null) } }
        pending.clear()
        scope.cancel()
    }

    init {
        channel.setMethodCallHandler { call, result ->
            pending.add(result)
            scope.launch {
                try {
                    val value = withContext(Dispatchers.IO) {
                        when (call.method) {
                            "initialize" -> engine.initialize()
                            "snapshot" -> engine.snapshot()
                            "select" -> {
                                engine.select(requireNotNull(call.argument<String>("route")))
                                engine.snapshot()
                            }
                            "proxySettings" -> engine.proxySettings()
                            "connectProxy" -> {
                                engine.connectProxy(call.arguments as? Map<*, *> ?: emptyMap<String, Any>())
                                engine.snapshot()
                            }
                            "torSettings" -> engine.torSettings()
                            "validateTor" -> {
                                engine.validateTor(
                                    requireNotNull(call.argument<String>("mode")),
                                    call.argument<String>("bridges") ?: "",
                                    call.argument<Int>("socksPort") ?: 19050,
                                )
                                true
                            }
                            "connectTor" -> {
                                engine.connectTor(
                                    requireNotNull(call.argument<String>("mode")),
                                    call.argument<String>("bridges") ?: "",
                                    call.argument<Int>("socksPort") ?: 19050,
                                )
                                engine.snapshot()
                            }
                            "direct" -> {
                                engine.stop(true)
                                engine.snapshot()
                            }
                            else -> null
                        }
                    }
                    if (pending.remove(result)) {
                        if (value == null) result.notImplemented() else result.success(value)
                    }
                } catch (cancel: CancellationException) {
                    if (pending.remove(result)) result.error("NETWORK_CANCELLED", "Операция прервана.", null)
                    throw cancel
                } catch (error: BridgeValidationException) {
                    if (pending.remove(result)) result.error("TOR_BRIDGE", "Некорректная строка моста: ${error.lineNumber}", null)
                } catch (_: Exception) {
                    if (pending.remove(result)) result.error("NETWORK_FAILED", "Не удалось выполнить действие. Проверьте параметры подключения.", null)
                }
            }
        }
    }
}
