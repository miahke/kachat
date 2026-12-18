// SPDX-License-Identifier: AGPL-3.0-only
package com.panchat.network

/** A persisted route takes precedence over the legacy flag. Unknown routes stay blocked. */
object NetworkSelection {
    fun resolve(saved: Any?, legacySelected: Boolean): String = when {
        saved == null && !legacySelected -> "DIRECT"
        saved is String && isSelectable(saved) -> saved
        else -> "BLOCKED" // Includes the retired route "VK".
    }

    fun isSelectable(route: String): Boolean = route == "DIRECT" || route == "TOR" || route == "PROXY"

    fun protected(route: String): Boolean = route != "DIRECT"
}
