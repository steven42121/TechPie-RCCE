package club.geekpie.techpie.integrations.xiaomi

import com.xiaomi.xms.wearable.tasks.OnFailureListener
import com.xiaomi.xms.wearable.tasks.OnSuccessListener
import com.xiaomi.xms.wearable.tasks.Task
import java.util.concurrent.Executor
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class BandTasksTest {
    @Test
    fun missingVendorCallbackTimesOutAndLateCallbacksCannotResumeTheOldRequest() = runBlocking {
        val silent = WearableTestTask<String>()
        var delivered: String? = null
        assertNull(withTimeoutOrNull(50L) {
            silent.awaitXiaomiTask().also { delivered = it }
        })
        silent.succeed("obsolete device")
        silent.fail(IllegalStateException("late failure"))
        assertNull(delivered)

        // A timed-out request must not poison a new connection attempt.
        val retry = WearableTestTask<String>()
        val result = async(start = CoroutineStart.UNDISPATCHED) { retry.awaitXiaomiTask() }
        retry.succeed("current device")
        assertEquals("current device", result.await())
    }

    @Test
    fun cancellingAPageRequestIgnoresTheVendorCallback() = runBlocking {
        val pending = WearableTestTask<String>()
        var delivered: String? = null
        val request = async(start = CoroutineStart.UNDISPATCHED) {
            delivered = pending.awaitXiaomiTask()
        }
        request.cancel()
        request.join()
        pending.succeed("device after page closed")
        assertNull(delivered)
    }

    @Test
    fun sdkFailuresPropagateWithoutBeingConvertedToASuccessfulConnection() = runBlocking {
        val task = WearableTestTask<String>()
        val error = IllegalStateException("SDK rejected connection")
        val result = async(start = CoroutineStart.UNDISPATCHED) {
            runCatching { task.awaitXiaomiTask() }.exceptionOrNull()
        }
        task.fail(error)
        val failure = result.await()
        assertEquals(error.javaClass, failure?.javaClass)
        assertEquals(error.message, failure?.message)
    }
}

internal class WearableTestTask<T> : Task<T>() {
    private var success: OnSuccessListener<in T>? = null
    private var failure: OnFailureListener? = null
    private var completion: Result<T>? = null

    fun succeed(value: T) {
        completion = Result.success(value)
        success?.onSuccess(value)
    }
    fun fail(error: Exception) {
        completion = Result.failure(error)
        failure?.onFailure(error)
    }

    override fun isComplete() = false
    override fun isSuccessful() = false
    override fun isCanceled() = false
    override fun getResult(): T = error("Use the registered callback")
    override fun <X : Throwable> getResult(type: Class<X>): T = getResult()
    override fun getException(): Exception? = null

    override fun addOnSuccessListener(listener: OnSuccessListener<in T>): Task<T> {
        success = listener
        completion?.takeIf { it.isSuccess }?.let { listener.onSuccess(it.getOrThrow()) }
        return this
    }

    override fun addOnSuccessListener(executor: Executor, listener: OnSuccessListener<in T>) =
        addOnSuccessListener(listener)

    override fun addOnFailureListener(listener: OnFailureListener): Task<T> {
        failure = listener
        completion?.exceptionOrNull()?.let { listener.onFailure(it as Exception) }
        return this
    }

    override fun addOnFailureListener(executor: Executor, listener: OnFailureListener) =
        addOnFailureListener(listener)
}
