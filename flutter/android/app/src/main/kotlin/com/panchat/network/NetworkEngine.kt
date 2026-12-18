// SPDX-License-Identifier: AGPL-3.0-only
package com.panchat.network

import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import com.bitchat.android.net.route.NetworkDiagnostics
import com.bitchat.android.net.route.NetworkRoute
import com.bitchat.android.net.route.NetworkSecretStore
import com.bitchat.android.net.route.NetworkStage
import com.bitchat.android.net.route.SocksEndpoint
import com.google.gson.Gson
import com.panchat.tor.NativeTorManager
import com.panchat.tor.TorConfiguration
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch

/** Owns the selected route. A protected route remains selected when stopped or unavailable. */
class NetworkEngine private constructor(private val context: Context) {
    companion object {
        private const val DEFAULT_TOR_MODE = "WEBTUNNEL"
        private const val DEFAULT_SOCKS_PORT = 19050
        private const val BLOCKED_ERROR = "Выбранный маршрут недоступен. Выберите подключение заново."

        @Volatile private var instance: NetworkEngine? = null
        fun get(context: Context): NetworkEngine = instance ?: synchronized(this) {
            instance ?: NetworkEngine(context.applicationContext).also { instance = it }
        }
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val prefs = context.getSharedPreferences("kachat_network", Context.MODE_PRIVATE)
    private val secretStore = NetworkSecretStore.create(context)
    private val tor = NativeTorManager(context)
    private val gson = Gson()
    private var selectedRoute: String? = null
    private val route: String get() = selectedRoute ?: readRoute().also { selectedRoute = it }
    private var initialized = false
    private var generation = 0L
    private var state = "STOPPED"
    private var publicError: String? = null
    private var endpoint: SocksEndpoint? = null
    private var externalProxy: Map<String, Any>? = null
    private var torJob: Job? = null
    private var teardown: Job? = null

    private fun readRoute(): String {
        val saved = prefs.all["route"]
        val legacySelected = saved == null && try {
            context.getSharedPreferences("qwdtt_private", Context.MODE_PRIVATE)
                .getBoolean("selected", false)
        } catch (_: ClassCastException) {
            true
        }
        val resolved = NetworkSelection.resolve(saved, legacySelected)
        if (resolved == "BLOCKED" && saved != resolved) {
            // If disk persistence fails, still block in this process and retry migration at next launch.
            prefs.edit().putString("route", resolved).commit()
        }
        return resolved
    }

    private fun persistRoute(value: String, edit: SharedPreferences.Editor = prefs.edit()) {
        check(edit.putString("route", value).commit())
        selectedRoute = value
        initialized = true
    }

    @Synchronized fun initialize(): Map<String, Any?> {
        if (!initialized) {
            initialized = true
            try {
                when (route) {
                    "TOR" -> {
                        val config = torSettings()
                        val mode = config["mode"] as String
                        val bridges = config["bridges"] as String
                        val port = config["socksPort"] as Int
                        validateTor(mode, bridges, port)
                        startTor(mode, bridges, port)
                    }
                    "PROXY" -> {
                        val config = proxySettings()
                        require(config.isNotEmpty())
                        externalProxy = config
                        state = "READY"
                    }
                }
            } catch (_: Exception) {
                state = "ERROR"
                publicError = "Не удалось восстановить выбранный маршрут."
            }
        }
        return snapshot()
    }

    @Synchronized fun select(selectedRoute: String) {
        require(NetworkSelection.isSelectable(selectedRoute))
        persistRoute(selectedRoute)
        stopRuntime()
    }

    @Synchronized fun stop(direct: Boolean) {
        if (direct) persistRoute("DIRECT")
        stopRuntime()
    }

    @Synchronized fun serviceDestroyed(epoch: Long) {
        if (generation == epoch) stopRuntime(stopService = false)
    }

    /** Invalidate the endpoint immediately, then finish cleanup before a replacement starts. */
    private fun stopRuntime(stopService: Boolean = true) {
        ++generation
        endpoint = null
        externalProxy = null
        state = "STOPPED"
        publicError = null
        torJob?.let { previous ->
            previous.cancel()
            val priorCleanup = teardown
            teardown = scope.launch {
                priorCleanup?.join()
                previous.join()
                runCatching { tor.stop() }
            }
            NetworkDiagnostics.log.record(NetworkRoute.TOR, NetworkStage.STOPPED, 0)
        }
        torJob = null
        if (stopService) context.stopService(Intent(context, NetworkService::class.java))
    }

    @Synchronized fun torSettings(): Map<String, Any> = mapOf(
        "mode" to (prefs.getString("torMode", DEFAULT_TOR_MODE) ?: DEFAULT_TOR_MODE),
        "socksPort" to prefs.getInt("torPort", DEFAULT_SOCKS_PORT),
        "bridges" to (secretStore.get("tor:bridges") ?: ""),
    )

    fun validateTor(mode: String, bridges: String, port: Int) {
        require(port in 1024..65535 && bridges.toByteArray(Charsets.UTF_8).size <= 65536)
        TorConfiguration.bridgeLines(bridges, mode)
    }

    @Synchronized fun connectTor(mode: String, bridges: String, port: Int) {
        validateTor(mode, bridges, port)
        secretStore.put("tor:bridges", bridges)
        persistRoute("TOR", prefs.edit().putString("torMode", mode).putInt("torPort", port))
        startTor(mode, bridges, port)
    }

    private fun startTor(mode: String, bridges: String, port: Int) {
        stopRuntime(stopService = false)
        val cleanup = teardown
        val epoch = generation
        state = "STARTING"
        NetworkDiagnostics.log.clear()
        NetworkDiagnostics.log.record(NetworkRoute.TOR, NetworkStage.STARTING)
        val service = Intent(context, NetworkService::class.java).putExtra("generation", epoch)
        try {
            context.startForegroundService(service)
        } catch (error: Exception) {
            runCatching { context.stopService(service) }
            state = "ERROR"
            publicError = "Не удалось запустить службу Tor."
            throw error
        }
        torJob = scope.launch {
            cleanup?.join()
            try {
                ensureActive()
                val ready = tor.start(bridges, mode, port)
                synchronized(this@NetworkEngine) {
                    if (generation == epoch) {
                        endpoint = ready
                        state = "READY"
                    }
                }
            } catch (cancel: CancellationException) {
                synchronized(this@NetworkEngine) {
                    if (generation == epoch) {
                        state = "ERROR"
                        publicError = "Подключение Tor прервано. Повторите попытку."
                    }
                }
                throw cancel
            } catch (_: Exception) {
                synchronized(this@NetworkEngine) {
                    if (generation == epoch) {
                        state = "ERROR"
                        publicError = "Tor не подключился. Проверьте мосты и сведения о подключении."
                    }
                }
            }
        }
    }

    @Synchronized fun proxySettings(): Map<String, Any> {
        val saved = secretStore.get("proxy:settings") ?: return emptyMap()
        return ExternalProxySettings.validate(gson.fromJson(saved, Map::class.java))
    }

    @Synchronized fun connectProxy(settings: Map<*, *>) {
        val valid = ExternalProxySettings.validate(settings)
        secretStore.put("proxy:settings", gson.toJson(valid))
        persistRoute("PROXY")
        stopRuntime()
        externalProxy = valid
        // The Dart proxy client checks reachability before releasing traffic.
        state = "READY"
    }

    @Synchronized fun snapshot(): Map<String, Any?> {
        val route = route
        val rawTor = tor.snapshot()
        val visibleTor = when {
            route != "TOR" || state == "STOPPED" ->
                mapOf("state" to "STOPPED", "percent" to 0, "stage" to "STOPPED", "error" to null)
            state == "STARTING" && (teardown?.isCompleted == false || rawTor["state"] != "STARTING") ->
                mapOf("state" to "STARTING", "percent" to 0, "stage" to "CONFIGURING", "error" to null)
            state == "ERROR" && rawTor["state"] != "ERROR" ->
                mapOf("state" to "ERROR", "percent" to 0, "stage" to "CONNECTION_ERROR", "error" to "CONNECTION_ERROR")
            else -> rawTor
        }
        val config = prefs.all
        val torStatus = visibleTor + mapOf(
            "mode" to (config["torMode"] as? String ?: DEFAULT_TOR_MODE),
            "socksPort" to (config["torPort"] as? Int ?: DEFAULT_SOCKS_PORT),
        )
        if (route == "TOR") {
            val stage = NetworkStage.valueOf(visibleTor["stage"] as String)
            NetworkDiagnostics.log.record(NetworkRoute.TOR, stage, (visibleTor["percent"] as Int).coerceIn(0, 100))
        }
        return mapOf(
            "route" to route,
            "selected" to NetworkSelection.protected(route),
            "state" to if (route == "BLOCKED") "ERROR" else state,
            "generation" to generation,
            "error" to if (route == "BLOCKED") BLOCKED_ERROR else publicError,
            "proxy" to externalProxy,
            "tor" to torStatus,
            "socks" to endpoint?.let { mapOf("port" to it.port, "username" to it.username, "password" to it.password) },
            "events" to NetworkDiagnostics.log.events.value.map {
                mapOf("stage" to it.stage.name, "label" to it.stage.label, "progress" to it.progress, "route" to it.route.name)
            },
        )
    }
}
