package club.geekpie.techpie.integrations.xiaomi

import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Looper
import com.xiaomi.xms.wearable.auth.AuthApi
import com.xiaomi.xms.wearable.auth.Permission
import com.xiaomi.xms.wearable.Status
import com.xiaomi.xms.wearable.exception.PermissionDeniedException
import com.xiaomi.xms.wearable.notify.NotifyApi
import com.xiaomi.xms.wearable.message.MessageApi
import com.xiaomi.xms.wearable.message.OnMessageReceivedListener
import com.xiaomi.xms.wearable.node.Node
import com.xiaomi.xms.wearable.node.NodeApi
import com.xiaomi.xms.wearable.service.OnServiceConnectionListener
import com.xiaomi.xms.wearable.service.ServiceApi
import com.xiaomi.xms.wearable.tasks.Task
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import org.junit.Assert.*
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.json.JSONObject
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
@OptIn(ExperimentalCoroutinesApi::class)
@Config(sdk = [28], application = Application::class)
class XiaomiWearableClientTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()

    @Before
    fun resetMessageFixture() {
        shadowOf(Looper.getMainLooper()).idle()
        assertNull(MessageApiShadow.listener)
        MessageApiShadow.addCount = 0
        MessageApiShadow.removed.clear()
        MessageApiShadow.sent.clear()
        MessageApiShadow.sentNodes.clear()
        MessageApiShadow.sendTasks.clear()
        MessageApiShadow.delayRemove = false
        MessageApiShadow.autoSend = false
        MessageApiShadow.addTask = null
        MessageApiShadow.removeTask = null
    }

    @After
    fun finishAsyncCleanup() {
        shadowOf(Looper.getMainLooper()).idle()
    }

    @Test
    fun constructionStatusAndDisposalDoNotBindXms() {
        val updates = mutableListOf<Map<String, Any?>>()
        val client = XiaomiWearableClient(context, { _, _ -> error("No request expected") }, updates::add)
        assertEquals(false, client.status()["serviceConnected"])
        assertNull(client.status()["nodeId"])
        client.disconnect()
        client.dispose()
        shadowOf(Looper.getMainLooper()).idle()
        assertTrue(updates.isEmpty())
        assertTrue(shadowOf(RuntimeEnvironment.getApplication()).boundServiceConnections.isEmpty())
    }

    @Test
    fun missingCompanionReturnsTheExistingErrorAndRemainsDisconnected() {
        val client = XiaomiWearableClient(context, { _, _ -> emptyMap<String, Any>() }, {})
        var success = false
        var error: String? = null
        client.execute("refresh", { success = true }, { code, _ -> error = code }, { fail() })
        shadowOf(Looper.getMainLooper()).idle()
        assertFalse(success)
        assertEquals("SERVICE_UNAVAILABLE", error)
        assertNull(client.status()["nodeId"])
        assertEquals(false, client.status()["permissionGranted"])
        assertTrue(shadowOf(RuntimeEnvironment.getApplication()).boundServiceConnections.isEmpty())
        client.dispose()
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class])
    fun timeoutReleasesTheListenerAndIgnoresItsCallbacksDuringRetry() {
        installCompanion()
        val updates = mutableListOf<Map<String, Any?>>()
        val errors = mutableListOf<String>()
        val client = XiaomiWearableClient(context, { _, _ -> error("No request expected") }, updates::add)
        val main = shadowOf(Looper.getMainLooper())
        val firstRequest = WearableTestTask<List<Node>?>()
        NodeApiShadow.nodes = firstRequest

        try {
            client.execute("refresh", { fail("Unexpected success") }, { code, _ -> errors.add(code) }, { fail() })
            main.idle()
            assertTrue(errors.toString(), errors.isEmpty())
            val oldListener = checkNotNull(ServiceApiShadow.listener)
            main.idleFor(8, TimeUnit.SECONDS)

            assertEquals(listOf("TIMEOUT"), errors)
            assertEquals(false, updates.last()["serviceConnected"])
            assertNull(ServiceApiShadow.listener)

            val retry = WearableTestTask<List<Node>?>()
            NodeApiShadow.nodes = retry
            var retryStatus: Map<String, Any?>? = null
            client.execute("refresh", { retryStatus = it }, { code, _ -> errors.add(code) }, { fail() })
            main.idle()
            val newListener = checkNotNull(ServiceApiShadow.listener)
            assertNotSame(oldListener, newListener)

            oldListener.onServiceConnected()
            oldListener.onServiceDisconnected()
            firstRequest.succeed(listOf(Node("obsolete", "Old device")))
            main.idle()
            assertEquals(1, updates.size)
            assertNull(client.status()["nodeId"])
            assertSame(newListener, ServiceApiShadow.listener)

            // A successful IPC must restore this state even without a fresh
            // connection callback from an already-bound SDK singleton.
            retry.succeed(emptyList())
            main.idle()
            assertEquals(true, retryStatus?.get("serviceConnected"))
            assertEquals(listOf("TIMEOUT"), errors)
        } finally {
            client.dispose()
        }
        assertNull(ServiceApiShadow.listener)
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class])
    fun immediateDisconnectCancelsTheRequestAndDisposalRejectsNewRequests() {
        installCompanion()
        val updates = mutableListOf<Map<String, Any?>>()
        val errors = mutableListOf<String>()
        val client = XiaomiWearableClient(context, { _, _ -> error("No request expected") }, updates::add)
        val main = shadowOf(Looper.getMainLooper())
        val pending = WearableTestTask<List<Node>?>()
        NodeApiShadow.nodes = pending
        client.execute("refresh", { fail() }, { code, _ -> errors.add(code) }, { fail() })
        val listener = checkNotNull(ServiceApiShadow.listener)

        client.disconnect()
        main.idle()
        assertEquals(listOf("DISCONNECTED"), errors)
        assertNull(ServiceApiShadow.listener)
        listener.onServiceConnected()
        pending.succeed(listOf(Node("obsolete", "Old device")))
        main.idle()
        assertTrue(updates.isEmpty())
        assertNull(client.status()["nodeId"])

        val retry = WearableTestTask<List<Node>?>()
        NodeApiShadow.nodes = retry
        var success = false
        client.execute("refresh", { success = true }, { code, _ -> errors.add(code) }, { fail() })
        retry.succeed(emptyList())
        main.idle()
        assertTrue(success)
        client.dispose()
        client.execute("refresh", { fail() }, { code, _ -> errors.add(code) }, { fail() })
        assertEquals(listOf("DISCONNECTED", "DISCONNECTED"), errors)
        assertNull(ServiceApiShadow.listener)
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class])
    fun serviceDisconnectionCancelsPendingDiscoveryAndUnregistersItsSession() {
        installCompanion()
        val updates = mutableListOf<Map<String, Any?>>()
        val errors = mutableListOf<String>()
        val client = XiaomiWearableClient(context, { _, _ -> error("No request expected") }, updates::add)
        val pending = WearableTestTask<List<Node>?>()
        NodeApiShadow.nodes = pending
        val main = shadowOf(Looper.getMainLooper())
        try {
            client.execute("refresh", { fail() }, { code, _ -> errors.add(code) }, { fail() })
            val listener = checkNotNull(ServiceApiShadow.listener)
            listener.onServiceConnected()
            main.idle()
            assertEquals(true, client.status()["serviceConnected"])

            listener.onServiceDisconnected()
            main.idle()
            assertEquals(listOf("DISCONNECTED"), errors)
            assertEquals(false, updates.last()["serviceConnected"])
            assertNotNull(updates.last()["lastError"])
            assertNull(ServiceApiShadow.listener)

            val count = updates.size
            listener.onServiceConnected()
            pending.succeed(listOf(Node("obsolete", "Old device")))
            main.idle()
            assertEquals(count, updates.size)
            assertNull(client.status()["nodeId"])
        } finally {
            client.dispose()
        }
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class, AuthApiShadow::class, MessageApiShadow::class])
    fun repeatedRefreshReusesTheListenerAndRevokedPermissionCancelsPendingReplies() {
        installCompanion()
        val updates = mutableListOf<Map<String, Any?>>()
        val snapshot = CompletableDeferred<Map<*, *>>()
        var snapshotCancelled = false
        val client = XiaomiWearableClient(context, { _, _ ->
            try { snapshot.await() } finally { snapshotCancelled = true }
        }, updates::add)
        val main = shadowOf(Looper.getMainLooper())

        fun refresh(granted: Boolean) {
            NodeApiShadow.nodes = WearableTestTask()
            NodeApiShadow.installed = WearableTestTask()
            AuthApiShadow.permission = WearableTestTask()
            var success = false
            client.execute("refresh", { success = true }, { code, _ -> fail(code) }, { fail() })
            NodeApiShadow.nodes.succeed(listOf(Node("current", " Device ")))
            main.idle()
            AuthApiShadow.permission.succeed(granted)
            main.idle()
            if (granted) {
                NodeApiShadow.installed.succeed(true)
                main.idle()
                MessageApiShadow.addTask?.succeed(null)
                main.idle()
            }
            assertTrue(success)
        }

        try {
            refresh(true)
            val listener = checkNotNull(MessageApiShadow.listener)
            listener.onMessageReceived("current", "{\"t\":\"schedule.req\"}".toByteArray())
            main.idle()
            assertFalse(snapshotCancelled)
            assertNotNull(client.status()["lastMessageAt"])

            refresh(true)
            assertSame(listener, MessageApiShadow.listener)
            assertEquals(1, MessageApiShadow.addCount)
            assertFalse(snapshotCancelled)

            refresh(false)
            assertEquals(false, client.status()["permissionGranted"])
            assertNull(client.status()["wearAppInstalled"])
            assertNull(MessageApiShadow.listener)
            assertEquals(listOf("current"), MessageApiShadow.removed)
            assertTrue(snapshotCancelled)

            val count = updates.size
            snapshot.complete(mapOf("t" to "schedule.snap"))
            listener.onMessageReceived("current", "{\"t\":\"ping\"}".toByteArray())
            main.idle()
            assertEquals(count, updates.size)
            assertTrue(MessageApiShadow.sent.isEmpty())
        } finally {
            client.dispose()
        }
        assertNull(ServiceApiShadow.listener)
    }

    private fun installCompanion() {
        val action = Intent("com.xiaomi.wearable.XMS_WEARABLE_SERVICE").setPackage("com.mi.health")
        val component = ComponentName("com.mi.health", "TestWearableService")
        val packageManager = shadowOf(context.packageManager)
        packageManager.addServiceIfNotPresent(component).apply {
            enabled = true
            applicationInfo.enabled = true
        }
        packageManager.addIntentFilterForService(component, IntentFilter(action.action))
        // Only the public APIs are shadowed: instrumenting the obfuscated SDK
        // superclass produces invalid constructor bytecode in Robolectric.
        shadowOf(RuntimeEnvironment.getApplication()).declareActionUnbindable(action.action)
        assertNotNull(context.packageManager.resolveService(action, 0))
    }

    @Test
    @Config(shadows = [MessageApiShadow::class])
    fun listenerReplacementWaitsForRemovalAndDetachedForwarderIgnoresNullOrLateMessages() {
        installCompanion()
        val main = shadowOf(Looper.getMainLooper())
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        var delivered = 0
        try {
            val first = scope.async { XiaomiMessageListeners.add(context, "first") { _, _ -> delivered++ } }
            main.idle()
            MessageApiShadow.addTask!!.succeed(null)
            main.idle()
            val registration = first.getCompleted()
            val old = registration.listener
            old.receive(null, null)
            old.receive("first", null)
            old.onMessageReceived("first", ByteArray(16_385))
            assertEquals(0, delivered)
            old.onMessageReceived("first", byteArrayOf(1))
            assertEquals(1, delivered)

            MessageApiShadow.delayRemove = true
            XiaomiMessageListeners.release(registration)
            assertTrue(old.detached)
            main.idle()
            val second = scope.async { XiaomiMessageListeners.add(context, "second") { _, _ -> delivered++ } }
            main.idle()
            assertEquals(1, MessageApiShadow.addCount)
            assertFalse(second.isCompleted)
            old.onMessageReceived("first", byteArrayOf(2))
            assertEquals(1, delivered)

            MessageApiShadow.listener = null // SDK changes its field after Task completion.
            MessageApiShadow.removeTask!!.succeed(null)
            main.idle()
            assertEquals(2, MessageApiShadow.addCount)
            MessageApiShadow.addTask!!.succeed(null)
            main.idle()
            val next = second.getCompleted()
            MessageApiShadow.delayRemove = false
            XiaomiMessageListeners.release(next)
            main.idle()
        } finally {
            scope.cancel()
        }
    }

    @Test
    @Config(shadows = [MessageApiShadow::class])
    fun cancelledPendingAddDetachesImmediatelyAndCleansUpBeforeTheNextRegistration() {
        installCompanion()
        val main = shadowOf(Looper.getMainLooper())
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        try {
            val first = scope.async { XiaomiMessageListeners.add(context, "first") { _, _ -> fail("Detached host") } }
            main.idle()
            val pending = MessageApiShadow.addTask!!
            val old = MessageApiShadow.listener as XiaomiMessageForwarder
            first.cancel()
            main.idle()
            assertTrue(old.detached)
            val second = scope.async { XiaomiMessageListeners.add(context, "second") { _, _ -> } }
            main.idle()
            assertEquals(1, MessageApiShadow.addCount)
            pending.succeed(null)
            main.idle()
            assertEquals(listOf("first"), MessageApiShadow.removed)
            assertEquals(2, MessageApiShadow.addCount)
            MessageApiShadow.addTask!!.succeed(null)
            main.idle()
            XiaomiMessageListeners.release(second.getCompleted())
            main.idle()
        } finally {
            scope.cancel()
        }
    }

    @Test
    @Config(shadows = [MessageApiShadow::class])
    fun failedRemovalRemainsDetachedAndIsRetriedBeforeAddingANewListener() {
        installCompanion()
        val main = shadowOf(Looper.getMainLooper())
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        try {
            val first = scope.async { XiaomiMessageListeners.add(context, "first") { _, _ -> } }
            main.idle()
            MessageApiShadow.addTask!!.succeed(null)
            main.idle()
            val registration = first.getCompleted()
            MessageApiShadow.delayRemove = true
            XiaomiMessageListeners.release(registration)
            main.idle()
            MessageApiShadow.removeTask!!.fail(IllegalStateException("temporary failure"))
            main.idle()
            assertTrue(registration.listener.detached)
            MessageApiShadow.delayRemove = false
            val second = scope.async { XiaomiMessageListeners.add(context, "second") { _, _ -> } }
            main.idle()
            assertEquals(listOf("first", "first"), MessageApiShadow.removed)
            assertEquals(2, MessageApiShadow.addCount)
            MessageApiShadow.addTask!!.succeed(null)
            main.idle()
            XiaomiMessageListeners.release(second.getCompleted())
            main.idle()
        } finally {
            scope.cancel()
        }
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class, AuthApiShadow::class, MessageApiShadow::class, NotifyApiShadow::class])
    fun permissionDialogOutlivesOrdinaryTimeoutAndRejectionPreservesTheDevice() {
        installCompanion()
        val main = shadowOf(Looper.getMainLooper())
        val errors = mutableListOf<Pair<String, String>>()
        val client = XiaomiWearableClient(context, { _, _ -> emptyMap<String, Any>() }, {})
        try {
            NodeApiShadow.nodes = WearableTestTask()
            AuthApiShadow.permission = WearableTestTask()
            client.execute("refresh", {}, { code, message -> errors.add(code to message) }, { fail() })
            NodeApiShadow.nodes.succeed(listOf(Node("current", "Device")))
            main.idle()
            AuthApiShadow.permission.succeed(false)
            main.idle()
            assertEquals(true, client.status()["serviceConnected"])
            assertEquals("current", client.status()["nodeId"])

            AuthApiShadow.requested = WearableTestTask()
            client.execute("requestPermission", {}, { code, message -> errors.add(code to message) }, { fail() })
            main.idleFor(9, TimeUnit.SECONDS)
            assertTrue(errors.isEmpty())
            AuthApiShadow.requested.fail(PermissionDeniedException("declined"))
            main.idle()
            assertEquals("PERMISSION_DENIED", errors.last().first)
            assertEquals("current", client.status()["nodeId"])
            assertEquals(false, client.status()["permissionGranted"])

            NotifyApiShadow.delivery = WearableTestTask()
            client.execute("sendNotification", { fail() }, { code, message -> errors.add(code to message) }, { fail() })
            NotifyApiShadow.delivery.succeed(Status.RESULT_CANCELLED)
            main.idle()
            assertEquals("小米穿戴通信失败，请检查配对和授权后重试", errors.last().second)
            assertEquals("current", client.status()["nodeId"])

            AuthApiShadow.requested = WearableTestTask()
            client.execute("requestPermission", {}, { code, message -> errors.add(code to message) }, { fail() })
            main.idleFor(120, TimeUnit.SECONDS)
            assertEquals("TIMEOUT", errors.last().first)
            assertEquals("current", client.status()["nodeId"])

            NotifyApiShadow.delivery = WearableTestTask()
            client.execute("sendNotification", { fail() }, { code, message -> errors.add(code to message) }, { fail() })
            NotifyApiShadow.delivery.succeed(Status.RESULT_DISCONNECTED)
            main.idle()
            assertEquals("DISCONNECTED", errors.last().first)
            assertNull(client.status()["nodeId"])
        } finally {
            client.dispose()
        }
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class, AuthApiShadow::class])
    fun nullNodesAndPermissionAreTreatedAsUnavailableData() {
        installCompanion()
        val main = shadowOf(Looper.getMainLooper())
        val client = XiaomiWearableClient(context, { _, _ -> emptyMap<String, Any>() }, {})
        try {
            NodeApiShadow.nodes = WearableTestTask()
            client.execute("refresh", {}, { code, _ -> fail(code) }, { fail() })
            NodeApiShadow.nodes.succeed(null)
            main.idle()
            assertNull(client.status()["nodeId"])
            assertEquals(true, client.status()["serviceConnected"])

            NodeApiShadow.nodes = WearableTestTask()
            AuthApiShadow.permission = WearableTestTask()
            client.execute("refresh", {}, { code, _ -> fail(code) }, { fail() })
            NodeApiShadow.nodes.succeed(listOf(Node("current", "Device")))
            main.idle()
            AuthApiShadow.permission.succeed(null)
            main.idle()
            assertEquals(false, client.status()["permissionGranted"])
            assertEquals("current", client.status()["nodeId"])
        } finally {
            client.dispose()
        }
    }

    private fun onlineClient(snapshot: suspend (String, Map<String, Any?>) -> Map<*, *>): XiaomiWearableClient {
        installCompanion()
        val main = shadowOf(Looper.getMainLooper())
        NodeApiShadow.nodes = WearableTestTask()
        NodeApiShadow.installed = WearableTestTask()
        AuthApiShadow.permission = WearableTestTask()
        MessageApiShadow.autoSend = true
        val client = XiaomiWearableClient(context, snapshot, {})
        client.execute("refresh", {}, { code, _ -> fail(code) }, { fail() })
        NodeApiShadow.nodes.succeed(listOf(Node("current", "Device")))
        main.idle()
        AuthApiShadow.permission.succeed(true)
        main.idle()
        NodeApiShadow.installed.succeed(true)
        main.idle()
        MessageApiShadow.addTask!!.succeed(null)
        main.idle()
        return client
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class, AuthApiShadow::class, MessageApiShadow::class])
    fun switchingDevicesClearsThePreviousNodesCommunicationHistory() {
        val client = onlineClient { _, _ -> emptyMap<String, Any>() }
        val main = shadowOf(Looper.getMainLooper())
        try {
            val previous = checkNotNull(MessageApiShadow.listener)
            val pong = JSONObject().put("t", "pong").toString().toByteArray()
            previous.onMessageReceived("current", pong)
            main.idle()
            assertNotNull(client.status()["lastPongAt"])

            NodeApiShadow.nodes = WearableTestTask()
            AuthApiShadow.permission = WearableTestTask()
            client.execute("refresh", {}, { code, _ -> fail(code) }, { fail() })
            NodeApiShadow.nodes.succeed(listOf(Node("next", "New device")))
            main.idle()
            AuthApiShadow.permission.succeed(false)
            main.idle()
            previous.onMessageReceived("current", pong)
            main.idle()

            val status = client.status()
            assertEquals("next", status["nodeId"])
            assertNull(status["lastPongAt"])
            assertNull(status["lastMessageAt"])
            assertEquals(emptyList<String>(), status["messages"])
        } finally { client.dispose() }
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class, AuthApiShadow::class, MessageApiShadow::class])
    fun onlineRequestRoutesOnlyTheImageFieldsAndDoesNotLogImageData() {
        val calls = mutableListOf<Pair<String, Map<String, Any?>>>()
        val client = onlineClient { method, args ->
            calls.add(method to args)
            mapOf("png" to "online-image", "generatedAt" to 10L, "expiresAt" to 20L, "privateKey" to "never-export")
        }
        try {
            MessageApiShadow.listener!!.onMessageReceived("current", "{\"t\":\"ecard.req\",\"requestId\":\"qr-1\"}".toByteArray())
            shadowOf(Looper.getMainLooper()).idle()
            assertEquals(listOf("ecardRequest" to mapOf("requestId" to "qr-1")), calls)
            val reply = JSONObject(MessageApiShadow.sent.single())
            assertEquals("ecard.snap", reply.getString("t"))
            assertEquals("qr-1", reply.getString("requestId"))
            assertEquals("online-image", reply.getString("png"))
            assertFalse(reply.has("privateKey"))
            assertFalse(client.status().toString().contains("online-image"))
        } finally { client.dispose() }
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class, AuthApiShadow::class, MessageApiShadow::class])
    fun largeOnlineImageUsesBoundedIdentifiedJsonFragments() {
        val image = "A".repeat(10_000)
        val client = onlineClient { _, _ -> mapOf("png" to image, "generatedAt" to 10L, "expiresAt" to 20L) }
        try {
            MessageApiShadow.listener!!.onMessageReceived("current", "{\"t\":\"ecard.req\",\"requestId\":\"qr-2\"}".toByteArray())
            shadowOf(Looper.getMainLooper()).idle()
            val packets = MessageApiShadow.sent.map(::JSONObject)
            assertTrue(packets.size > 1)
            val transfer = packets.first().getString("transferId")
            val joined = packets.mapIndexed { index, packet ->
                assertEquals("ecard.snap.chunk", packet.getString("t"))
                assertEquals(transfer, packet.getString("transferId"))
                assertEquals("qr-2", packet.getString("requestId"))
                assertEquals(index, packet.getInt("seq"))
                assertEquals(packets.size, packet.getInt("total"))
                assertTrue(packet.toString().toByteArray(Charsets.UTF_8).size <= 2400)
                packet.getString("data")
            }.joinToString("")
            assertEquals(joined.length, packets.first().getInt("size"))
            assertEquals(image, JSONObject(joined).getString("png"))
            assertEquals("qr-2", JSONObject(joined).getString("requestId"))
        } finally { client.dispose() }
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class, AuthApiShadow::class, MessageApiShadow::class])
    fun repeatedOnlineRequestIsDeduplicatedAndNewRequestCancelsTheOldReply() {
        val old = CompletableDeferred<Map<*, *>>()
        val next = CompletableDeferred<Map<*, *>>()
        val calls = mutableListOf<String>()
        var cancelled = false
        val client = onlineClient { _, args ->
            val id = args["requestId"] as String
            calls.add(id)
            if (id == "old") try { old.await() } finally { cancelled = true } else next.await()
        }
        try {
            val listener = MessageApiShadow.listener!!
            fun request(id: String) {
                listener.onMessageReceived("current", JSONObject().put("t", "ecard.req").put("requestId", id).toString().toByteArray())
                shadowOf(Looper.getMainLooper()).idle()
            }
            request("old"); request("old")
            assertEquals(listOf("old"), calls)
            request("new")
            assertTrue(cancelled)
            old.complete(mapOf("png" to "obsolete"))
            next.complete(mapOf("png" to "current-image"))
            shadowOf(Looper.getMainLooper()).idle()
            assertEquals(listOf("old", "new"), calls)
            assertEquals("new", JSONObject(MessageApiShadow.sent.single()).getString("requestId"))
            assertFalse(MessageApiShadow.sent.toString().contains("obsolete"))
        } finally { client.dispose() }
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class, AuthApiShadow::class, MessageApiShadow::class])
    fun onlineTimeoutReportsCorrelatedErrorAndPageExitDropsLateImage() {
        val pending = CompletableDeferred<Map<*, *>>()
        val client = onlineClient { _, _ -> pending.await() }
        try {
            val listener = MessageApiShadow.listener!!
            listener.onMessageReceived("current", "{\"t\":\"ecard.req\",\"requestId\":\"slow\"}".toByteArray())
            val main = shadowOf(Looper.getMainLooper())
            main.idleFor(8, TimeUnit.SECONDS)
            val error = JSONObject(MessageApiShadow.sent.single())
            assertEquals("TIMEOUT", error.getString("code"))
            assertEquals("slow", error.getString("requestId"))
            assertFalse(error.has("png"))
            MessageApiShadow.sent.clear()
            listener.onMessageReceived("current", "{\"t\":\"ecard.req\"}".toByteArray())
            main.idle()
            client.disconnect()
            pending.complete(mapOf("png" to "late-image"))
            main.idle()
            assertTrue(MessageApiShadow.sent.isEmpty())
            assertNull(MessageApiShadow.listener)
        } finally { client.dispose() }
    }

    @Test
    @Config(shadows = [ServiceApiShadow::class, NodeApiShadow::class, AuthApiShadow::class, MessageApiShadow::class])
    fun invalidOnlineIdsNeverReachTheHostAndFailuresDoNotLeakExceptionText() {
        var calls = 0
        val client = onlineClient { _, _ -> calls++; error("private-test-marker") }
        try {
            val listener = MessageApiShadow.listener!!
            listener.onMessageReceived("current", "{\"t\":\"ecard.req\",\"requestId\":false}".toByteArray())
            val main = shadowOf(Looper.getMainLooper())
            main.idle()
            assertEquals(0, calls)
            assertEquals("INVALID_REQUEST", JSONObject(MessageApiShadow.sent.single()).getString("code"))
            MessageApiShadow.sent.clear()
            listener.onMessageReceived("current", "{\"t\":\"ecard.req\",\"requestId\":\"safe\"}".toByteArray())
            main.idle()
            assertEquals(1, calls)
            assertEquals("ONLINE_CODE_UNAVAILABLE", JSONObject(MessageApiShadow.sent.single()).getString("code"))
            assertFalse(MessageApiShadow.sent.toString().contains("private-test-marker"))
        } finally { client.dispose() }
    }

    @Implements(value = ServiceApi::class, isInAndroidSdk = false)
    class ServiceApiShadow {
        @Implementation
        fun __constructor__(context: Context) = Unit

        @Implementation
        fun registerServiceConnectionListener(value: OnServiceConnectionListener) {
            check(listener == null)
            listener = value
        }

        @Implementation
        fun unregisterServiceConnectionListener(value: OnServiceConnectionListener) {
            if (listener === value) listener = null
        }

        companion object {
            var listener: OnServiceConnectionListener? = null
        }
    }

    @Implements(value = NodeApi::class, isInAndroidSdk = false)
    class NodeApiShadow {
        @Implementation
        fun __constructor__(context: Context) = Unit

        @Implementation
        fun getConnectedNodes(): Task<List<Node>?> = nodes

        @Implementation
        fun isWearAppInstalled(id: String): Task<Boolean> = installed

        companion object {
            internal lateinit var nodes: WearableTestTask<List<Node>?>
            internal lateinit var installed: WearableTestTask<Boolean>
        }
    }

    @Implements(value = AuthApi::class, isInAndroidSdk = false)
    class AuthApiShadow {
        @Implementation
        fun __constructor__(context: Context) = Unit

        @Implementation
        fun checkPermission(id: String, requested: Permission): Task<Boolean?> = permission

        @Implementation
        fun requestPermission(id: String, vararg permissions: Permission): Task<Array<Permission>> = requested

        companion object {
            internal lateinit var permission: WearableTestTask<Boolean?>
            internal lateinit var requested: WearableTestTask<Array<Permission>>
        }
    }

    @Implements(value = NotifyApi::class, isInAndroidSdk = false)
    class NotifyApiShadow {
        @Implementation
        fun __constructor__(context: Context) = Unit

        @Implementation
        fun sendNotify(id: String, title: String, content: String): Task<Status> = delivery

        companion object { internal lateinit var delivery: WearableTestTask<Status> }
    }

    @Implements(value = MessageApi::class, isInAndroidSdk = false)
    class MessageApiShadow {
        @Implementation
        fun __constructor__(context: Context) = Unit

        @Implementation
        fun addListener(id: String, value: OnMessageReceivedListener): Task<Void?> {
            addCount++
            listener = value
            return WearableTestTask<Void?>().also { addTask = it }
        }

        @Implementation
        fun removeListener(id: String): Task<Void?> {
            removed.add(id)
            val task = WearableTestTask<Void?>()
            removeTask = task
            if (!delayRemove) {
                listener = null
                task.succeed(null)
            }
            return task
        }

        @Implementation
        fun sendMessage(id: String, bytes: ByteArray): Task<Void?> {
            sent.add(String(bytes, Charsets.UTF_8))
            sentNodes.add(id)
            return WearableTestTask<Void?>().also {
                sendTasks.add(it)
                if (autoSend) it.succeed(null)
            }
        }

        companion object {
            var listener: OnMessageReceivedListener? = null
            internal var addTask: WearableTestTask<Void?>? = null
            internal var removeTask: WearableTestTask<Void?>? = null
            var delayRemove = false
            var autoSend = false
            var addCount = 0
            val removed = mutableListOf<String>()
            val sent = mutableListOf<String>()
            val sentNodes = mutableListOf<String>()
            internal val sendTasks = mutableListOf<WearableTestTask<Void?>>()
        }
    }
}
