package com.nym.bar

import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BoundedShareReaderTest {
    @Test
    fun keepsOneReaderAndBoundsPendingDelivery() {
        val reader = BoundedShareReader()
        val firstStarted = CountDownLatch(1)
        val finishFirst = CountDownLatch(1)
        val posted = LinkedBlockingQueue<() -> Unit>()
        val delivered = mutableListOf<Int?>()
        try {
            val post: (() -> Unit) -> Unit = { posted.add(it); Unit }
            val deliver: (Int?) -> Unit = { delivered.add(it); Unit }
            assertTrue(reader.enqueue({
                firstStarted.countDown()
                check(finishFirst.await(3, TimeUnit.SECONDS))
                1
            }, post, deliver))
            assertTrue(firstStarted.await(3, TimeUnit.SECONDS))
            assertTrue(reader.enqueue({ 2 }, post, deliver))
            assertFalse(reader.enqueue({ 3 }, post, deliver))
            assertTrue(posted.isEmpty())
            finishFirst.countDown()
            val first = checkNotNull(posted.poll(3, TimeUnit.SECONDS))
            val second = checkNotNull(posted.poll(3, TimeUnit.SECONDS))
            // Delivery still holds both slots, even though provider I/O has finished.
            assertFalse(reader.enqueue({ 3 }, post, deliver))
            first()
            second()
            assertEquals(listOf(1, 2), delivered)
            assertTrue(reader.enqueue({ 4 }, post, deliver))
            checkNotNull(posted.poll(3, TimeUnit.SECONDS))()
            assertEquals(listOf(1, 2, 4), delivered)
        } finally {
            finishFirst.countDown()
            reader.close()
        }
    }
}
