package com.bitchat.android.net.route

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

enum class NetworkRoute { TOR }

enum class NetworkStage(val label: String) {
    STARTING("Запуск"),
    CONFIGURING("Проверка конфигурации"),
    LISTENING("Запуск локального прокси"),
    BOOTSTRAPPING("Соединение с сетью Tor"),
    READY("Готово к передаче"),
    STOPPED("Остановлено"),
    TIMEOUT("Время подключения истекло"),
    CONFIGURATION_ERROR("Ошибка конфигурации или запуска ядра"),
    BOOTSTRAP_ERROR("Ошибка подключения к сети Tor"),
    CONNECTION_ERROR("Соединение завершилось с ошибкой"),
}

data class NetworkDiagnosticEvent(
    val sequence: Long,
    val route: NetworkRoute,
    val stage: NetworkStage,
    val progress: Int?,
    val elapsedMillis: Long = 0,
)

/** Accepts only predefined stages and numeric progress, never upstream logs, URLs or secrets. */
class NetworkDiagnosticLog(private val capacity: Int = 128) {
    init {
        require(capacity in 1..512)
    }

    private var sequence = 0L
    private var started = System.nanoTime()
    private val mutableEvents = MutableStateFlow<List<NetworkDiagnosticEvent>>(emptyList())
    val events = mutableEvents.asStateFlow()

    @Synchronized
    fun record(route: NetworkRoute, stage: NetworkStage, progress: Int? = null) {
        require(progress == null || progress in 0..100)
        val previous = mutableEvents.value.lastOrNull()
        if (previous?.route == route && previous.stage == stage && previous.progress == progress)
            return
        mutableEvents.value =
            (mutableEvents.value +
                    NetworkDiagnosticEvent(
                        ++sequence,
                        route,
                        stage,
                        progress,
                        (System.nanoTime() - started) / 1_000_000,
                    ))
                .takeLast(capacity)
    }

    @Synchronized
    fun clear() {
        mutableEvents.value = emptyList()
        started = System.nanoTime()
    }
}

object NetworkDiagnostics {
    val log = NetworkDiagnosticLog()
}
