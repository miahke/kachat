package com.panchat.network

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NetworkSelectionTest {
    @Test fun retiredRoutesRemainBlocked() {
        assertEquals("BLOCKED", NetworkSelection.resolve("VK", false))
        assertEquals("BLOCKED", NetworkSelection.resolve(null, true))
        assertEquals("BLOCKED", NetworkSelection.resolve("BLOCKED", false))
        assertTrue(NetworkSelection.protected("BLOCKED"))
        assertFalse(NetworkSelection.isSelectable("VK"))
        assertFalse(NetworkSelection.isSelectable("BLOCKED"))
    }

    @Test fun freshInstallationUsesDirect() {
        assertEquals("DIRECT", NetworkSelection.resolve(null, false))
        assertFalse(NetworkSelection.protected("DIRECT"))
    }

    @Test fun corruptPreferencesRemainBlocked() {
        assertEquals("BLOCKED", NetworkSelection.resolve("unknown", false))
        assertEquals("BLOCKED", NetworkSelection.resolve(42, false))
    }

    @Test fun savedRoutesOverrideLegacyFlag() {
        for (route in listOf("DIRECT", "TOR", "PROXY")) {
            assertEquals(route, NetworkSelection.resolve(route, true))
        }
    }
}
