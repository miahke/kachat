package com.nym.bar

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock

/** Only the app and holders of its immutable notification PendingIntent enter here. */
class NymCallLaunchActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            if (savedInstanceState != null) return
            val answer = when (intent.action) {
                NymRing.ACTION_OPEN -> false
                NymRing.ACTION_ANSWER -> true
                else -> return
            }
            val callId = intent.getStringExtra(NymRing.EXTRA_CALL_ID).orEmpty()
            if (answer && callId.isEmpty()) return
            val token = grants.issue(CallLaunch(answer, callId))
            startActivity(Intent(this, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                putExtra(EXTRA_GRANT, token)
            })
        } finally {
            finish()
        }
    }

    companion object {
        private const val EXTRA_GRANT = "com.nym.bar.call.launch_grant"
        private val grants = CallLaunchGrants(SystemClock::elapsedRealtime)

        internal fun consume(intent: Intent?): CallLaunch? {
            if (intent == null) return null
            return try {
                val token = intent.getStringExtra(EXTRA_GRANT)
                intent.removeExtra(EXTRA_GRANT)
                grants.consume(token)
            } catch (_: RuntimeException) {
                null
            }
        }
    }
}
