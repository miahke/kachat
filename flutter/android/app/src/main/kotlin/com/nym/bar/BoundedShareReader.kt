package com.nym.bar

import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.Semaphore
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/** At most one provider read at a time, with one additional request admitted. */
internal class BoundedShareReader {
    private val slots = Semaphore(2)
    private val worker = ThreadPoolExecutor(
        1, 1, 30L, TimeUnit.SECONDS, ArrayBlockingQueue<Runnable>(1),
    ).apply { allowCoreThreadTimeOut(true) }

    fun <T> enqueue(read: () -> T?, post: (() -> Unit) -> Unit, deliver: (T?) -> Unit): Boolean {
        if (!slots.tryAcquire()) return false
        try {
            worker.execute {
                val payload = try {
                    read()
                } catch (_: Exception) {
                    null
                }
                // Also bound the number of completed payloads waiting for the UI thread.
                post {
                    try {
                        deliver(payload)
                    } finally {
                        slots.release()
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            slots.release()
            return false
        }
        return true
    }

    internal fun close() {
        worker.shutdownNow()
    }
}
