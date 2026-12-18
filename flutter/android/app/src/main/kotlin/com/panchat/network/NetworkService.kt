// SPDX-License-Identifier: AGPL-3.0-only
package com.panchat.network

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.os.IBinder
import com.nym.bar.MainActivity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Foreground lifetime and progress notification for the user-selected Tor route. */
class NetworkService : Service() {
    companion object {
        private const val CHANNEL_ID = "kachat_network_route"
        private const val NOTIFICATION_ID = 4108
    }

    @Volatile private var generation: Long? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun onCreate() {
        super.onCreate()
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL_ID, "Tor и прокси", NotificationManager.IMPORTANCE_LOW))
        startForeground(NOTIFICATION_ID, notification("Запуск Tor…", null))
        scope.launch {
            var lastStatus: Triple<Long, String, Int?>? = null
            while (isActive) {
                runCatching {
                    val data = NetworkEngine.get(this@NetworkService).snapshot()
                    val epoch = data["generation"] as Long
                    if (epoch == generation && data["route"] == "TOR") {
                        val state = data["state"] as String
                        val tor = data["tor"] as Map<*, *>
                        val percent = when (state) {
                            "READY" -> 100
                            "STARTING" -> (tor["percent"] as Int).coerceIn(0, 99)
                            else -> null
                        }
                        val status = Triple(epoch, state, percent)
                        if (status != lastStatus) {
                            val body = when (state) {
                                "READY" -> "Локальный прокси Tor готов"
                                "STARTING" -> "Загрузка сети Tor: $percent %"
                                "ERROR" -> "Tor не подключился. Откройте сведения о подключении."
                                else -> "Tor остановлен"
                            }
                            manager.notify(NOTIFICATION_ID, notification(body, percent))
                            lastStatus = status
                        }
                    }
                }
                delay(1000)
            }
        }
    }

    private fun notification(text: String, percent: Int?): Notification {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_upload_done)
            .setContentTitle("kachat · Tor")
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .apply { if (percent != null) setProgress(100, percent, false) }
            .build()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.hasExtra("generation") == true) generation = intent.getLongExtra("generation", -1)
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) { stopSelf() }

    override fun onDestroy() {
        scope.cancel()
        generation?.let { NetworkEngine.get(this).serviceDestroyed(it) }
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
