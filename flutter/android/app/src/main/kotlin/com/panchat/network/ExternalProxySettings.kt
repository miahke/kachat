// SPDX-License-Identifier: AGPL-3.0-only
package com.panchat.network

import java.net.Inet6Address
import java.net.InetAddress

object ExternalProxySettings {
    private val label = Regex("^[A-Za-z0-9_](?:[A-Za-z0-9_-]*[A-Za-z0-9_])?$")
    private val ipv4 = Regex("^\\d{1,3}(?:\\.\\d{1,3}){3}$")

    fun isValidProxyHost(host: String): Boolean {
        if (host.isEmpty() || host.length > 253) return false
        if (host.contains(':')) {
            return try { InetAddress.getByName(host) is Inet6Address } catch (_: Exception) { false }
        }
        if (ipv4.matches(host)) return host.split('.').all { it.toIntOrNull() in 0..255 }
        return host.split('.').all { it.length in 1..63 && label.matches(it) }
    }

    fun validate(raw: Map<*, *>): Map<String, Any> {
        val type = raw["type"] as? String ?: error("Proxy type required")
        val host = raw["host"] as? String ?: ""
        val number = raw["port"] as? Number ?: error("Proxy port required")
        val port = number.toInt()
        val user = raw["username"] as? String ?: ""
        val password = raw["password"] as? String ?: ""
        require(type in setOf("HTTP", "HTTPS", "SOCKS5"))
        require(isValidProxyHost(host))
        require(port in 1..65535 && number.toDouble() == port.toDouble())
        require(user.toByteArray(Charsets.UTF_8).size <= 255 && password.toByteArray(Charsets.UTF_8).size <= 255)
        require(':' !in user && (user.isNotEmpty() || password.isEmpty()))
        require((user + password).none { it.isISOControl() })
        return mapOf("type" to type, "host" to host, "port" to port, "username" to user, "password" to password)
    }
}
