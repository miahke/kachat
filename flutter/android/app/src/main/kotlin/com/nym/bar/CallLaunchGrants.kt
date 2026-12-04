package com.nym.bar

import java.util.UUID

internal data class CallLaunch(val answer: Boolean, val callId: String)

/** Short-lived, one-use handoff between the private call launcher and the exported activity. */
internal class CallLaunchGrants(
    private val nowMs: () -> Long,
    private val lifetimeMs: Long = 10_000L,
) {
    private data class Grant(val launch: CallLaunch, val expiresAt: Long)
    private val pending = LinkedHashMap<String, Grant>()

    @Synchronized
    fun issue(launch: CallLaunch): String {
        val now = nowMs()
        pending.values.removeAll { it.expiresAt <= now }
        if (pending.size >= 8) pending.remove(pending.keys.first())
        val token = UUID.randomUUID().toString()
        pending[token] = Grant(launch, now + lifetimeMs)
        return token
    }

    @Synchronized
    fun consume(token: String?): CallLaunch? {
        if (token == null) return null
        val grant = pending.remove(token) ?: return null
        return grant.launch.takeIf { nowMs() < grant.expiresAt }
    }
}
