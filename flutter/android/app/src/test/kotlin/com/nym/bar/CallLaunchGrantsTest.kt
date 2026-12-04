package com.nym.bar

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CallLaunchGrantsTest {
    @Test
    fun missingOrUnissuedGrantDoesNotAuthorizeCallLaunch() {
        val grants = CallLaunchGrants({ 0L })
        assertNull(grants.consume(null))
        assertNull(grants.consume("not-issued"))
    }

    @Test
    fun issuedGrantReturnsOnlyItsBoundActionOnce() {
        val grants = CallLaunchGrants({ 0L })
        val open = CallLaunch(answer = false, callId = "")
        val answer = CallLaunch(answer = true, callId = "call")
        val openToken = grants.issue(open)
        val answerToken = grants.issue(answer)
        assertEquals(answer, grants.consume(answerToken))
        assertNull(grants.consume(answerToken))
        assertEquals(open, grants.consume(openToken))
    }

    @Test
    fun expiredGrantDoesNotAuthorizeCallLaunch() {
        var time = 0L
        val grants = CallLaunchGrants({ time }, lifetimeMs = 50L)
        val token = grants.issue(CallLaunch(answer = false, callId = ""))
        time = 50L
        assertNull(grants.consume(token))
    }
}
