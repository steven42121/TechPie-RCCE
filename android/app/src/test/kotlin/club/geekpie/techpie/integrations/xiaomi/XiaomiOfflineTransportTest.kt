package club.geekpie.techpie.integrations.xiaomi

import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.content.IntentFilter
import android.os.Looper
import club.geekpie.techpie.BandBridge
import club.geekpie.techpie.integrations.xiaomi.XiaomiWearableClientTest.AuthApiShadow
import club.geekpie.techpie.integrations.xiaomi.XiaomiWearableClientTest.MessageApiShadow
import club.geekpie.techpie.integrations.xiaomi.XiaomiWearableClientTest.NodeApiShadow
import club.geekpie.techpie.integrations.xiaomi.XiaomiWearableClientTest.ServiceApiShadow
import com.xiaomi.xms.wearable.node.Node
import com.xiaomi.xms.wearable.exception.PermissionDeniedException
import com.xiaomi.xms.wearable.exception.DeviceDisconnectedException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.FlutterException
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.StandardMethodCodec
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.TimeUnit
import java.lang.reflect.Proxy

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28], application = Application::class, shadows = [
    ServiceApiShadow::class, NodeApiShadow::class, AuthApiShadow::class, MessageApiShadow::class,
])
class XiaomiOfflineTransportTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val main get() = shadowOf(Looper.getMainLooper())
    private val clients = mutableListOf<XiaomiWearableClient>()
    private val updates = mutableListOf<Map<String, Any?>>()
    private val hostCalls = mutableListOf<Pair<String, Map<String, Any?>>>()

    @Before
    fun setUp() {
        main.idle()
        assertNull(MessageApiShadow.listener)
        MessageApiShadow.sent.clear()
        MessageApiShadow.sentNodes.clear()
        MessageApiShadow.sendTasks.clear()
        MessageApiShadow.removed.clear()
        MessageApiShadow.addCount = 0
        MessageApiShadow.delayRemove = false
        MessageApiShadow.autoSend = true
        MessageApiShadow.addTask = null
        MessageApiShadow.removeTask = null
        val component = ComponentName("com.mi.health", "OfflineTransportTestService")
        shadowOf(context.packageManager).apply {
            addServiceIfNotPresent(component).apply { enabled = true; applicationInfo.enabled = true }
            addIntentFilterForService(component, IntentFilter("com.xiaomi.wearable.XMS_WEARABLE_SERVICE"))
        }
        shadowOf(RuntimeEnvironment.getApplication()).declareActionUnbindable(
            "com.xiaomi.wearable.XMS_WEARABLE_SERVICE",
        )
    }

    @After
    fun cleanUp() {
        clients.forEach(XiaomiWearableClient::dispose)
        main.idle()
        assertNull(MessageApiShadow.listener)
        assertNull(ServiceApiShadow.listener)
    }

    private fun client(
        granted: Boolean = true, installed: Boolean = true,
        host: suspend (String, Map<String, Any?>) -> Map<*, *> = { _, args -> credential(args) },
    ): XiaomiWearableClient {
        val client = XiaomiWearableClient(context, { method, args ->
            hostCalls.add(method to args)
            host(method, args)
        }, updates::add).also(clients::add)
        refresh(client, granted = granted, installed = installed)
        return client
    }

    private fun refresh(
        client: XiaomiWearableClient, id: String = "current",
        granted: Boolean = true, installed: Boolean = true,
    ) {
        NodeApiShadow.nodes = WearableTestTask()
        NodeApiShadow.installed = WearableTestTask()
        AuthApiShadow.permission = WearableTestTask()
        var completed = false
        client.execute("refresh", { completed = true }, { code, _ -> fail(code) }, { fail() })
        NodeApiShadow.nodes.succeed(listOf(Node(id, "Test device")))
        main.idle()
        AuthApiShadow.permission.succeed(granted)
        main.idle()
        if (granted) {
            NodeApiShadow.installed.succeed(installed)
            main.idle()
            MessageApiShadow.addTask?.succeed(null)
            main.idle()
        }
        assertTrue(completed)
    }

    private fun credential(args: Map<String, Any?>): Map<String, Any?> = mapOf(
        "t" to "offline.cred",
        "cardID" to "fixture-card", "privateKey" to "secret-key-marker",
        "pubX" to "fixture-x", "pubY" to "fixture-y", "authorInfo" to "secret-author-marker",
        "checksum" to 17, "expiresAt" to 1_800_000_000L, "totalUses" to 20,
    ) + args.filterKeys { it == "requestId" || it == "accountScope" }

    private fun request(
        requestId: Any? = "offline-1", accountScope: Any? = "account-A", type: String = "offline.cred.req",
        extra: Map<String, Any?> = emptyMap(),
    ) {
        val packet = JSONObject(extra).put("t", type)
        if (requestId != null) packet.put("requestId", requestId)
        if (accountScope != null) packet.put("accountScope", accountScope)
        MessageApiShadow.listener!!.onMessageReceived("current", packet.toString().toByteArray())
        main.idle()
    }

    private fun execute(
        client: XiaomiWearableClient, method: String, expectedNodeId: String? = "current",
    ): Pair<Boolean, String?> {
        var success = false
        var error: String? = null
        client.execute(method, { success = true }, { code, _ -> error = code }, { fail("Unknown method") },
            expectedNodeId = expectedNodeId)
        main.idle()
        return success to error
    }

    private fun errorPacket(code: String, id: String? = "offline-1", scope: String? = "account-A") {
        val packet = JSONObject(MessageApiShadow.sent.single())
        assertEquals("offline.cred", packet.getString("t"))
        assertEquals(code, packet.getString("code"))
        assertTrue(packet.getString("error").isNotBlank())
        assertEquals(id, packet.opt("requestId"))
        assertEquals(scope, packet.opt("accountScope"))
        assertFalse(packet.has("privateKey"))
        assertFalse(packet.has("cardID"))
        assertEquals(setOfNotNull("t", "code", "error",
            id?.let { "requestId" }, scope?.let { "accountScope" }), packet.keys().asSequence().toSet())
    }

    @Test
    fun offlineIsManualOnlyAndUsesTheSubscriptionNodeWithExactEchoAndWhitelist() {
        val client = client { _, args -> credential(args) + mapOf(
            "t" to "untrusted.type", "extraSecret" to "secret-extra-marker", "png" to "image-marker",
        ) }
        assertTrue(hostCalls.isEmpty())
        assertTrue(MessageApiShadow.sent.isEmpty())
        request(extra = mapOf("nodeId" to "attacker-device"))
        assertEquals(listOf("offlineCredentialRequest" to mapOf(
            "requestId" to "offline-1", "accountScope" to "account-A", "nodeId" to "current",
        )), hostCalls)
        val reply = JSONObject(MessageApiShadow.sent.single())
        assertEquals("offline.cred", reply.getString("t"))
        assertEquals("offline-1", reply.getString("requestId"))
        assertEquals("account-A", reply.getString("accountScope"))
        assertEquals("secret-key-marker", reply.getString("privateKey"))
        assertEquals(1_800_000_000L, reply.getLong("expiresAt"))
        assertEquals(credential(hostCalls.single().second).keys, reply.keys().asSequence().toSet())
        assertEquals(listOf("current"), MessageApiShadow.sentNodes)
        assertEquals("sent", client.status()["offlinePhase"])
        for (marker in listOf("secret-key-marker", "secret-author-marker", "secret-extra-marker", "image-marker", "attacker-device")) {
            assertFalse(updates.toString().contains(marker))
            assertFalse(client.status().toString().contains(marker))
        }
    }

    @Test
    fun invalidOfflineCorrelationNeverReachesHostAndReflectsOnlyValidatedFields() {
        client()
        for (id in listOf(null, JSONObject.NULL, false, 42, "", "bad id", "x".repeat(65), "非ASCII", "x\n")) {
            MessageApiShadow.sent.clear()
            request(requestId = id)
            errorPacket("INVALID_REQUEST", id = null)
        }
        for (scope in listOf(null, JSONObject.NULL, false, 42, "", " 	", "x".repeat(129))) {
            MessageApiShadow.sent.clear()
            request(accountScope = scope)
            errorPacket("INVALID_REQUEST", scope = null)
        }
        assertTrue(hostCalls.isEmpty())
        MessageApiShadow.sent.clear()
        request(requestId = "A._:-09".padEnd(64, 'x'), accountScope = "a".repeat(128))
        assertEquals(1, hostCalls.size)
        assertEquals(64, JSONObject(MessageApiShadow.sent.single()).getString("requestId").length)
    }

    @Test
    fun legacyOfflineRequestUsesTrustedNodeWithoutInventingCorrelation() {
        val client = client { _, args -> credential(args) + mapOf(
            "requestId" to "host-internal-id", "accountScope" to "host-account-marker",
            "extraSecret" to "secret-extra-marker",
        ) }
        assertTrue(hostCalls.isEmpty())
        request(null, null, extra = mapOf("nodeId" to "attacker-device"))
        assertEquals(listOf("offlineCredentialRequest" to mapOf("nodeId" to "current")), hostCalls)
        val packet = JSONObject(MessageApiShadow.sent.single())
        assertEquals(credential(emptyMap()).keys, packet.keys().asSequence().toSet())
        assertEquals("offline.cred", packet.getString("t"))
        assertEquals("secret-key-marker", packet.getString("privateKey"))
        assertEquals(listOf("current"), MessageApiShadow.sentNodes)
        for (marker in listOf("host-internal-id", "host-account-marker", "secret-extra-marker", "attacker-device")) {
            assertFalse(packet.toString().contains(marker))
            assertFalse(client.status().toString().contains(marker))
        }
    }

    @Test
    fun explicitlyInvalidCorrelationPairCannotFallBackToLegacy() {
        client()
        for ((id, scope) in listOf(
            JSONObject.NULL to JSONObject.NULL, "" to "", false to 42,
            JSONObject.NULL to null, null to JSONObject.NULL,
        )) {
            MessageApiShadow.sent.clear()
            request(id, scope)
            errorPacket("INVALID_REQUEST", null, null)
        }
        assertTrue(hostCalls.isEmpty())
    }

    @Test
    fun legacyHostErrorsAndTimeoutNeverInventCorrelationOrExposeCredentials() {
        val pending = CompletableDeferred<Map<*, *>>()
        var mode = "deny"
        client { _, args -> when (mode) {
            "deny" -> mapOf("code" to "OFFLINE_CONSENT_REQUIRED", "error" to "secret-host-detail",
                "requestId" to "internal", "accountScope" to "internal")
            "mixed" -> credential(args) + mapOf("code" to "CONSENT_REQUIRED")
            "throw" -> error("secret-host-detail")
            else -> pending.await()
        } }
        for ((next, code) in listOf("deny" to "OFFLINE_CONSENT_REQUIRED",
            "mixed" to "INVALID_RESPONSE", "throw" to "OFFLINE_CREDENTIAL_UNAVAILABLE")) {
            mode = next
            MessageApiShadow.sent.clear()
            request(null, null)
            errorPacket(code, null, null)
            assertFalse(MessageApiShadow.sent.toString().contains("secret-host-detail"))
        }
        mode = "pending"
        MessageApiShadow.sent.clear()
        request(null, null)
        main.idleFor(8, TimeUnit.SECONDS)
        errorPacket("TIMEOUT", null, null)
        assertFalse(updates.toString().contains("secret-host-detail"))
    }

    @Test
    fun legacyAndModernRequestsDeduplicateAndSupersedeInBothDirections() {
        for (legacyFirst in listOf(true, false)) {
            hostCalls.clear()
            MessageApiShadow.sent.clear()
            val pending = CompletableDeferred<Map<*, *>>()
            val client = client { _, args ->
                if (hostCalls.size == 1) withContext(NonCancellable) { pending.await() } else credential(args)
            }
            if (legacyFirst) { request(null, null); request(null, null) } else { request(); request() }
            assertEquals(1, hostCalls.size)
            if (legacyFirst) request() else request(null, null)
            assertEquals(2, hostCalls.size)
            pending.complete(credential(hostCalls.first().second))
            main.idle()
            val packet = JSONObject(MessageApiShadow.sent.single())
            assertEquals(legacyFirst, packet.has("requestId"))
            assertEquals(legacyFirst, packet.has("accountScope"))
            client.dispose()
            main.idle()
        }
    }

    @Test
    fun noAuthorizationOrUninstalledAppNeverCallsOfflineHost() {
        val client = client()
        val detached = MessageApiShadow.listener!!
        refresh(client, granted = false)
        detached.onMessageReceived("current", "{\"t\":\"offline.cred.req\",\"requestId\":\"a\",\"accountScope\":\"b\"}".toByteArray())
        main.idle()
        assertTrue(hostCalls.isEmpty())
        assertTrue(MessageApiShadow.sent.isEmpty())
        refresh(client, installed = false)
        request()
        assertTrue(hostCalls.isEmpty())
        errorPacket("OFFLINE_CREDENTIAL_UNAVAILABLE")
    }

    @Test
    fun uninstalledAppCancelsPendingCodeImageAndRejectsNewRequestsUntilReinstalled() {
        val pending = CompletableDeferred<Map<*, *>>()
        val client = client { _, args ->
            if (args["requestId"] == "pending") {
                withContext(NonCancellable) { pending.await() }
            } else {
                mapOf("png" to "current-image")
            }
        }
        try {
            request(requestId = "pending", type = "ecard.req")
            assertEquals("host", client.status()["onlinePhase"])

            refresh(client, installed = false)
            assertEquals("cancelled", client.status()["onlinePhase"])
            pending.complete(mapOf("png" to "obsolete-image"))
            main.idle()
            assertTrue(MessageApiShadow.sent.isEmpty())

            request(requestId = "uninstalled", type = "ecard.req")
            val rejected = JSONObject(MessageApiShadow.sent.single())
            assertEquals("ecard.snap", rejected.getString("t"))
            assertEquals("uninstalled", rejected.getString("requestId"))
            assertEquals("SERVICE_NOT_READY", rejected.getString("code"))
            assertFalse(rejected.has("png"))

            refresh(client)
            request(requestId = "reinstalled", type = "ecard.req")
            val delivered = JSONObject(MessageApiShadow.sent.last())
            assertEquals("reinstalled", delivered.getString("requestId"))
            assertEquals("current-image", delivered.getString("png"))
            assertEquals(listOf("pending", "reinstalled"), hostCalls.map { it.second["requestId"] })
        } finally {
            pending.cancel()
        }
    }

    @Test
    fun absentHostAndHostExceptionUseCorrelatedFixedErrors() {
        client { _, _ -> error("secret-host-exception") }
        request()
        errorPacket("OFFLINE_CREDENTIAL_UNAVAILABLE")
        assertFalse(MessageApiShadow.sent.toString().contains("secret-host-exception"))
        assertFalse(updates.toString().contains("secret-host-exception"))
    }

    @Test
    fun emptyHostAndWrongScopeOrIdNeverExportCredentials() {
        var response: (Map<String, Any?>) -> Map<*, *> = { emptyMap<String, Any?>() }
        client { _, args -> response(args) }
        request()
        errorPacket("SESSION_MISMATCH")
        for (change in listOf(mapOf("accountScope" to "other-account"), mapOf("requestId" to "other-request"))) {
            MessageApiShadow.sent.clear()
            response = { credential(it) + change }
            request()
            errorPacket("SESSION_MISMATCH")
        }
    }

    @Test
    fun hostFailureIsAllowlistedAndMixedOrIncompleteSuccessIsRejected() {
        var response: (Map<String, Any?>) -> Map<*, *> = { args -> mapOf(
            "requestId" to args["requestId"], "accountScope" to args["accountScope"],
            "code" to "CONSENT_REQUIRED", "error" to "secret-host-message",
        ) }
        client { _, args -> response(args) }
        request()
        errorPacket("CONSENT_REQUIRED")
        assertFalse(MessageApiShadow.sent.toString().contains("secret-host-message"))
        for (code in listOf("OFFLINE_CONSENT_REQUIRED", "ACCOUNT_NOT_READY", "OFFLINE_GRANT_REQUIRED",
            "INVALID_CREDENTIAL", "PAYLOAD_TOO_LARGE", "OFFLINE_AUTHORIZATION_UNAVAILABLE")) {
            MessageApiShadow.sent.clear()
            response = { args -> mapOf("requestId" to args["requestId"], "accountScope" to args["accountScope"],
                "code" to code, "error" to "secret-host-message") }
            request()
            errorPacket(code)
        }
        MessageApiShadow.sent.clear()
        response = { args -> mapOf("requestId" to args["requestId"], "accountScope" to args["accountScope"],
            "code" to "secret-code-marker", "error" to "secret-host-message") }
        request()
        errorPacket("OFFLINE_CREDENTIAL_UNAVAILABLE")
        assertFalse(updates.toString().contains("secret-code-marker"))
        for (mutate in listOf<(Map<String, Any?>) -> Map<*, *>>(
            { credential(it) + mapOf("code" to "CONSENT_REQUIRED", "error" to "secret") },
            { credential(it) - "privateKey" },
            { credential(it) + mapOf("privateKey" to null) },
            { credential(it) + mapOf("expiresAt" to "wrong-type") },
        )) {
            MessageApiShadow.sent.clear()
            response = mutate
            request()
            errorPacket("INVALID_RESPONSE")
        }
    }

    @Test
    fun duplicateOfflineRequestsShareAJobAndDifferentScopeSupersedesEvenWithSameId() {
        val first = CompletableDeferred<Map<*, *>>()
        val second = CompletableDeferred<Map<*, *>>()
        var cancelled = false
        client { _, args ->
            if (args["accountScope"] == "account-A") try { first.await() } finally { cancelled = true }
            else second.await()
        }
        request(); request()
        assertEquals(1, hostCalls.size)
        request(accountScope = "account-B")
        assertTrue(cancelled)
        assertEquals(2, hostCalls.size)
        first.complete(credential(hostCalls.first().second))
        second.complete(credential(hostCalls.last().second))
        main.idle()
        assertEquals("account-B", JSONObject(MessageApiShadow.sent.single()).getString("accountScope"))
    }

    @Test
    fun newOfflineIdCancelsTheOldJobWithoutClaimingSuccess() {
        val pending = CompletableDeferred<Map<*, *>>()
        client { _, args -> if (args["requestId"] == "old") pending.await() else credential(args) }
        request(requestId = "old")
        request(requestId = "new")
        pending.complete(credential(hostCalls.first().second))
        main.idle()
        assertEquals("new", JSONObject(MessageApiShadow.sent.single()).getString("requestId"))
    }

    @Test
    fun offlineTimeoutHasEightSecondDeadlineAndTwoSecondBoundedErrorSend() {
        val pending = CompletableDeferred<Map<*, *>>()
        val client = client { _, _ -> pending.await() }
        MessageApiShadow.autoSend = false
        request()
        main.idleFor(7, TimeUnit.SECONDS)
        assertTrue(MessageApiShadow.sent.isEmpty())
        main.idleFor(1, TimeUnit.SECONDS)
        errorPacket("TIMEOUT")
        assertEquals("TIMEOUT", client.status()["offlineErrorCode"])
        main.idleFor(2, TimeUnit.SECONDS)
        MessageApiShadow.autoSend = true
        request(requestId = "retry")
        assertEquals(2, hostCalls.size)
        pending.complete(credential(hostCalls.last().second))
        main.idle()
        assertEquals(2, MessageApiShadow.sent.size)
        assertEquals("retry", JSONObject(MessageApiShadow.sent.last()).getString("requestId"))
    }

    @Test
    fun disconnectRevocationNodeChangeAndClearCancelLegacyAndModernLateHostResults() {
        for ((legacy, action) in listOf(false, true).flatMap { legacy ->
            listOf("disconnect", "revoke", "node", "clear").map { legacy to it }
        }) {
            MessageApiShadow.sent.clear()
            val pending = CompletableDeferred<Map<*, *>>()
            val client = client { _, _ -> withContext(NonCancellable) { pending.await() } }
            val listener = MessageApiShadow.listener!!
            if (legacy) request(null, null) else request()
            when (action) {
                "disconnect" -> client.disconnect()
                "revoke" -> refresh(client, granted = false)
                "node" -> refresh(client, id = "new-node")
                "clear" -> assertEquals(true to null, execute(client, "clearOfflineCredential"))
            }
            main.idle()
            pending.complete(credential(hostCalls.last().second))
            if (action != "clear") {
                listener.onMessageReceived("current", "{\"t\":\"offline.cred.req\"}".toByteArray())
            }
            main.idle()
            if (action == "clear") {
                assertEquals("offline.cred.clear", JSONObject(MessageApiShadow.sent.single()).getString("t"))
            } else assertTrue(MessageApiShadow.sent.isEmpty())
            assertEquals("cancelled", client.status()["offlinePhase"])
            client.dispose()
            main.idle()
        }
    }

    @Test
    fun clearCancelsPendingOfflineBeforeSendingAndAllowsExplicitRenewal() {
        val pending = CompletableDeferred<Map<*, *>>()
        val client = client { _, args ->
            if (args["requestId"] == "offline-1") withContext(NonCancellable) { pending.await() }
            else credential(args)
        }
        request()
        assertEquals(true to null, execute(client, "clearOfflineCredential"))
        assertEquals("offline.cred.clear", JSONObject(MessageApiShadow.sent.single()).getString("t"))
        assertEquals("cancelled", client.status()["offlinePhase"])
        pending.complete(credential(hostCalls.first().second))
        main.idle()
        assertEquals(1, MessageApiShadow.sent.size)
        request(requestId = "renew")
        assertEquals("renew", JSONObject(MessageApiShadow.sent.last()).getString("requestId"))
    }

    @Test
    fun clearForWrongOrMissingSelectedNodeDoesNotCancelCurrentDeviceRequest() {
        val pending = CompletableDeferred<Map<*, *>>()
        val client = client { _, _ -> pending.await() }
        request()
        assertEquals(false to "DEVICE_MISMATCH", execute(client, "clearOfflineCredential", "obsolete"))
        assertEquals(false to "DEVICE_MISMATCH", execute(client, "clearOfflineCredential", null))
        assertTrue(MessageApiShadow.sent.isEmpty())
        pending.complete(credential(hostCalls.single().second))
        main.idle()
        assertEquals("offline.cred", JSONObject(MessageApiShadow.sent.single()).getString("t"))
        assertEquals("sent", client.status()["offlinePhase"])
    }

    @Test
    fun bridgeForwardsSelectedNodeAndKeepsExistingNoArgumentMethodsWorking() {
        val handlers = mutableMapOf<String, BinaryMessenger.BinaryMessageHandler>()
        val messenger = Proxy.newProxyInstance(BinaryMessenger::class.java.classLoader,
            arrayOf(BinaryMessenger::class.java)) { _, method, args ->
            when (method.name) {
                "setMessageHandler" -> {
                    val channel = args!![0] as String
                    val handler = args[1] as? BinaryMessenger.BinaryMessageHandler
                    if (handler == null) handlers.remove(channel) else handlers[channel] = handler
                }
                "send" -> (args?.getOrNull(2) as? BinaryMessenger.BinaryReply)?.reply(null)
            }
            null
        } as BinaryMessenger
        val bridge = BandBridge(context, messenger)
        var result: Any? = null
        fun call(name: String, args: Any? = null) {
            result = null
            val encoded = StandardMethodCodec.INSTANCE.encodeMethodCall(MethodCall(name, args))
            encoded.flip()
            handlers.getValue("techpie/band").onMessage(encoded) { reply ->
                reply!!.flip()
                result = try { StandardMethodCodec.INSTANCE.decodeEnvelope(reply) }
                catch (error: FlutterException) { error }
            }
            main.idle()
        }
        try {
            NodeApiShadow.nodes = WearableTestTask()
            NodeApiShadow.installed = WearableTestTask()
            AuthApiShadow.permission = WearableTestTask()
            call("refresh")
            NodeApiShadow.nodes.succeed(listOf(Node("current", "Test device")))
            main.idle()
            AuthApiShadow.permission.succeed(true)
            main.idle()
            NodeApiShadow.installed.succeed(true)
            main.idle()
            MessageApiShadow.addTask!!.succeed(null)
            main.idle()
            assertEquals("current", (result as Map<*, *>)["nodeId"])
            call("clearOfflineCredential", mapOf("nodeId" to "wrong-node"))
            assertEquals("DEVICE_MISMATCH", (result as FlutterException).code)
            call("clearOfflineCredential")
            assertEquals("DEVICE_MISMATCH", (result as FlutterException).code)
            assertTrue(MessageApiShadow.sent.isEmpty())
            call("clearOfflineCredential", mapOf("nodeId" to "current"))
            assertTrue(result is Map<*, *>)
            assertEquals("offline.cred.clear", JSONObject(MessageApiShadow.sent.single()).getString("t"))
            MessageApiShadow.sent.clear()
            call("sendOfflineCredClear", mapOf("nodeId" to "wrong-node"))
            assertEquals("DEVICE_MISMATCH", (result as FlutterException).code)
            call("sendOfflineCredClear", mapOf("nodeId" to "current"))
            assertTrue(result is Map<*, *>)
            assertEquals("offline.cred.clear", JSONObject(MessageApiShadow.sent.single()).getString("t"))
            MessageApiShadow.sent.clear()
            call("sendOfflineCred")
            assertEquals("DEVICE_MISMATCH", (result as FlutterException).code)
            call("sendOfflineCred", mapOf("nodeId" to "current"))
            assertEquals("OFFLINE_CREDENTIAL_UNAVAILABLE", (result as FlutterException).code)
            errorPacket("OFFLINE_CREDENTIAL_UNAVAILABLE", null, null)
            MessageApiShadow.sent.clear()
            call("sendTest")
            assertTrue(result is Map<*, *>)
            assertEquals("ping", JSONObject(MessageApiShadow.sent.single()).getString("t"))
            MessageApiShadow.sent.clear()
            request() // A Dart host without offlineCredentialRequest replies notImplemented.
            errorPacket("OFFLINE_CREDENTIAL_UNAVAILABLE")
        } finally {
            bridge.dispose()
            main.idle()
        }
    }

    @Test
    fun clearWaitingForSendIsCancelledByDisconnectAndNeverTargetsTheReplacementNode() {
        for (serviceCallback in listOf(false, true)) {
            MessageApiShadow.sent.clear()
            MessageApiShadow.sendTasks.clear()
            MessageApiShadow.sentNodes.clear()
            val client = client { _, _ -> mapOf("png" to "P".repeat(6000)) }
            MessageApiShadow.autoSend = false
            request(type = "ecard.req")
            val oldSend = MessageApiShadow.sendTasks.single()
            var clearSucceeded = false
            client.execute("clearOfflineCredential", { clearSucceeded = true },
                { code, _ -> assertEquals("DISCONNECTED", code) }, { fail() }, expectedNodeId = "current")
            main.idle()
            assertEquals(1, MessageApiShadow.sent.size)
            if (serviceCallback) ServiceApiShadow.listener!!.onServiceDisconnected() else client.disconnect()
            main.idle()
            refresh(client, id = "replacement")
            oldSend.succeed(null)
            main.idle()
            assertFalse(clearSucceeded)
            assertEquals(1, MessageApiShadow.sent.size)
            assertEquals(false to "DEVICE_MISMATCH", execute(client, "clearOfflineCredential", "current"))
            assertFalse(MessageApiShadow.sentNodes.contains("replacement"))
            client.dispose()
            main.idle()
            MessageApiShadow.autoSend = true
        }
    }

    @Test
    fun explicitPhoneSyncRequiresTheCapturedNodeAndWaitsForSdkDelivery() {
        val client = client()
        assertTrue(hostCalls.isEmpty())
        for (node in listOf(null, "obsolete")) {
            assertEquals(false to "DEVICE_MISMATCH", execute(client, "sendOfflineCred", node))
        }
        assertTrue(hostCalls.isEmpty())
        MessageApiShadow.autoSend = false
        var success = false
        client.execute("sendOfflineCred", { success = true }, { code, _ -> fail(code) }, { fail() },
            expectedNodeId = "current")
        main.idle()
        assertFalse(success)
        assertEquals(listOf("offlineCredentialRequest" to mapOf("nodeId" to "current")), hostCalls)
        val packet = JSONObject(MessageApiShadow.sent.single())
        assertEquals(credential(emptyMap()).keys, packet.keys().asSequence().toSet())
        MessageApiShadow.sendTasks.single().succeed(null)
        main.idle()
        assertTrue(success)
        assertEquals("sent", client.status()["offlinePhase"])
    }

    @Test
    fun explicitPhoneSyncPropagatesFixedHostFailureAndRequiresAuthorization() {
        val client = client { _, _ -> mapOf("code" to "OFFLINE_CONSENT_REQUIRED", "error" to "secret-detail") }
        assertEquals(false to "OFFLINE_CONSENT_REQUIRED", execute(client, "sendOfflineCred"))
        errorPacket("OFFLINE_CONSENT_REQUIRED", null, null)
        assertFalse(client.status().toString().contains("secret-detail"))
        hostCalls.clear(); MessageApiShadow.sent.clear()
        refresh(client, granted = false)
        assertEquals(false to "PERMISSION_DENIED", execute(client, "sendOfflineCred"))
        refresh(client, installed = false)
        assertEquals(false to "XMS_FAILED", execute(client, "sendOfflineCred"))
        assertTrue(hostCalls.isEmpty())
        assertTrue(MessageApiShadow.sent.isEmpty())
    }

    @Test
    fun phoneSyncJoinsPendingWristExportWithoutCancellingOrDuplicatingIt() {
        for (legacy in listOf(true, false)) {
            hostCalls.clear()
            MessageApiShadow.sent.clear()
            val pending = CompletableDeferred<Map<*, *>>()
            val client = client { _, _ -> pending.await() }
            request(if (legacy) null else "wrist-auth", if (legacy) null else "account-A")
            var success = false
            var error: String? = null
            client.execute("sendOfflineCred", { success = true }, { code, _ -> error = code },
                { fail() }, expectedNodeId = "current")
            main.idle()
            assertEquals("One user action must not restart an existing export", 1, hostCalls.size)
            assertFalse(success)
            pending.complete(credential(hostCalls.single().second))
            main.idle()
            assertTrue(success)
            assertNull(error)
            assertEquals(1, MessageApiShadow.sent.size)
            val response = JSONObject(MessageApiShadow.sent.single())
            assertEquals(if (legacy) null else "wrist-auth", response.opt("requestId"))
            client.dispose()
            main.idle()
        }
    }

    @Test
    fun clearAndConnectionLossCancelExplicitPhoneSyncBeforeLateHostReply() {
        for (action in listOf("clear", "disconnect", "service")) {
            MessageApiShadow.sent.clear()
            hostCalls.clear()
            val pending = CompletableDeferred<Map<*, *>>()
            val client = client { _, _ -> withContext(NonCancellable) { pending.await() } }
            var success = false
            var error: String? = null
            client.execute("sendOfflineCred", { success = true }, { code, _ -> error = code }, { fail() },
                expectedNodeId = "current")
            main.idle()
            when (action) {
                "clear" -> assertEquals(true to null, execute(client, "sendOfflineCredClear"))
                "service" -> ServiceApiShadow.listener!!.onServiceDisconnected()
                else -> client.disconnect()
            }
            main.idle()
            assertEquals("DISCONNECTED", error)
            assertFalse(success)
            if (action != "clear") refresh(client, id = "replacement")
            pending.complete(credential(hostCalls.single().second))
            main.idle()
            if (action == "clear") {
                assertEquals("offline.cred.clear", JSONObject(MessageApiShadow.sent.single()).getString("t"))
            } else assertTrue(MessageApiShadow.sent.isEmpty())
            assertFalse(success)
            client.dispose()
            main.idle()
        }
    }

    @Test
    fun explicitPhoneSyncTimesOutAndDoesNotExportALateHostResult() {
        val pending = CompletableDeferred<Map<*, *>>()
        val client = client { _, _ -> withContext(NonCancellable) { pending.await() } }
        var error: String? = null
        client.execute("sendOfflineCred", { fail("Timeout reported success") }, { code, _ -> error = code },
            { fail() }, expectedNodeId = "current")
        main.idleFor(8, TimeUnit.SECONDS)
        assertEquals("TIMEOUT", error)
        pending.complete(credential(hostCalls.single().second))
        main.idle()
        assertTrue(MessageApiShadow.sent.isEmpty())
    }

    @Test
    fun clearStillCancelsOfflineWhenAnotherMethodIsBusy() {
        val pending = CompletableDeferred<Map<*, *>>()
        val client = client { method, _ ->
            if (method == "offlineCredentialRequest") pending.await() else CompletableDeferred<Map<*, *>>().await()
        }
        request()
        client.execute("syncCachedData", { fail() }, { _, _ -> }, { fail() })
        main.idle()
        assertEquals(false to "BUSY", execute(client, "clearOfflineCredential"))
        pending.complete(credential(hostCalls.first().second))
        main.idle()
        assertEquals("cancelled", client.status()["offlinePhase"])
        assertTrue(MessageApiShadow.sent.isEmpty())
    }

    @Test
    fun nullableUnlimitedUseCountSurvivesTheCredentialWhitelist() {
        client { _, args -> credential(args) + mapOf("totalUses" to null) }
        request()
        val reply = JSONObject(MessageApiShadow.sent.single())
        assertTrue(reply.has("totalUses"))
        assertTrue(reply.isNull("totalUses"))
    }

    @Test
    fun cachedSyncRequiresAuthorizationAndInstalledAppAndUsesOnlyExistingCallbacks() {
        val client = client { method, args ->
            when (method) {
                "scheduleRequest" -> { assertEquals(mapOf("week" to true), args); mapOf("t" to "schedule.week.snap") }
                "assignmentsRequest" -> { assertTrue(args.isEmpty()); mapOf("t" to "assignments.snap") }
                else -> error("Unexpected credential request")
            }
        }
        assertEquals(true to null, execute(client, "syncCachedData"))
        assertEquals(listOf("scheduleRequest", "assignmentsRequest"), hostCalls.map { it.first })
        assertEquals(listOf("schedule.week.snap", "assignments.snap"), MessageApiShadow.sent.map { JSONObject(it).getString("t") })
        hostCalls.clear(); MessageApiShadow.sent.clear()
        refresh(client, granted = false)
        assertEquals(false to "PERMISSION_DENIED", execute(client, "syncCachedData"))
        assertEquals(false to "PERMISSION_DENIED", execute(client, "clearOfflineCredential"))
        refresh(client, installed = false)
        assertEquals(false to "XMS_FAILED", execute(client, "syncCachedData"))
        assertEquals(false to "XMS_FAILED", execute(client, "clearOfflineCredential"))
        assertTrue(hostCalls.isEmpty())
        assertTrue(MessageApiShadow.sent.isEmpty())
    }

    @Test
    fun oldCachedSyncCannotSendAfterNodeChangesDuringHostCallback() {
        val pending = CompletableDeferred<Map<*, *>>()
        val client = client { _, _ -> pending.await() }
        client.execute("syncCachedData", { fail("Old sync succeeded") }, { code, _ -> assertEquals("DISCONNECTED", code) }, { fail() })
        // Refresh is serialized, but service disconnect may interrupt a method.
        ServiceApiShadow.listener!!.onServiceDisconnected()
        main.idle()
        pending.complete(mapOf("t" to "schedule.week.snap"))
        main.idle()
        assertEquals(1, hostCalls.size)
        assertTrue(MessageApiShadow.sent.isEmpty())
    }

    @Test
    fun mutexSerializesCompleteOnlineOfflineAndCachedMessages() {
        val client = client { method, args -> when (method) {
            "ecardRequest" -> mapOf("png" to "P".repeat(6000), "generatedAt" to 10L, "expiresAt" to 20L)
            "offlineCredentialRequest" -> credential(args) + mapOf("authorInfo" to "A".repeat(5000))
            "scheduleRequest" -> mapOf("t" to "schedule.week.snap", "data" to "S".repeat(6000))
            else -> mapOf("t" to "assignments.snap")
        } }
        MessageApiShadow.autoSend = false
        request(requestId = "qr", type = "ecard.req")
        request()
        client.execute("syncCachedData", {}, { code, _ -> fail(code) }, { fail() })
        main.idle()
        assertEquals(1, MessageApiShadow.sent.size)
        var index = 0
        while (index < MessageApiShadow.sendTasks.size) {
            assertTrue(index < 30)
            MessageApiShadow.sendTasks[index++].succeed(null)
            main.idle()
        }
        val packets = MessageApiShadow.sent.map(::JSONObject)
        val kinds = packets.map { it.getString("t") }
        assertEquals(listOf("ecard.snap.chunk", "offline.cred.chunk", "schedule.week.snap.chunk", "assignments.snap"), kinds.distinct())
        for (kind in kinds.distinct().filter { it.endsWith(".chunk") }) {
            val group = packets.filter { it.getString("t") == kind }
            val first = kinds.indexOf(kind)
            assertEquals(group.size, kinds.lastIndexOf(kind) - first + 1)
            assertEquals(group.size, group.first().getInt("total"))
            assertEquals(group.indices.toList(), group.map { it.getInt("seq") })
            assertTrue(group.all { it.toString().toByteArray().size <= 2400 })
        }
    }

    @Test
    fun cancellingOfflineMidTransferReleasesMutexAndStopsFurtherSecretPackets() {
        val client = client { _, args -> credential(args) + mapOf("authorInfo" to "A".repeat(5000)) }
        MessageApiShadow.autoSend = false
        request()
        assertEquals(1, MessageApiShadow.sent.size)
        val obsoleteTask = MessageApiShadow.sendTasks.single()
        MessageApiShadow.autoSend = true
        assertEquals(true to null, execute(client, "clearOfflineCredential"))
        assertEquals(2, MessageApiShadow.sent.size)
        assertEquals("offline.cred.clear", JSONObject(MessageApiShadow.sent.last()).getString("t"))
        obsoleteTask.succeed(null)
        main.idle()
        assertEquals(2, MessageApiShadow.sent.size)
    }

    @Test
    fun sdkPermissionLossOrDisconnectCancelsTheTransferWithoutAnErrorPayloadRetry() {
        for (error in listOf(PermissionDeniedException("secret-sdk-detail"),
            DeviceDisconnectedException("secret-sdk-detail"))) {
            val client = client { _, args -> credential(args) + mapOf("authorInfo" to "A".repeat(5000)) }
            MessageApiShadow.autoSend = false
            request()
            val count = MessageApiShadow.sent.size
            MessageApiShadow.sendTasks.last().fail(error)
            main.idle()
            assertEquals(count, MessageApiShadow.sent.size)
            assertEquals(false, client.status()["permissionGranted"])
            assertEquals("cancelled", client.status()["offlinePhase"])
            assertNull(MessageApiShadow.listener)
            assertFalse(updates.toString().contains("secret-sdk-detail"))
            client.dispose()
            main.idle()
            MessageApiShadow.autoSend = true
        }
    }

    @Test
    fun oversizedOfflineEnvelopeReturnsOnlyBoundedFailureWithoutSecretDiagnostics() {
        val client = client { _, args -> credential(args) + mapOf("authorInfo" to "A".repeat(131_072)) }
        request()
        errorPacket("OFFLINE_CREDENTIAL_UNAVAILABLE")
        assertEquals("error", client.status()["offlinePhase"])
        assertFalse(updates.toString().contains("secret-key-marker"))
    }

    @Test
    fun rawMessageKindsAndOnlineHostErrorsCannotEnterDiagnosticsOrReplies() {
        val client = client { _, _ -> mapOf("code" to "SESSION_MISMATCH", "error" to "secret-host-detail") }
        request(type = "secret-input-kind")
        assertTrue(hostCalls.isEmpty())
        assertFalse(updates.toString().contains("secret-input-kind"))
        request(requestId = "online", type = "ecard.req")
        val reply = JSONObject(MessageApiShadow.sent.single())
        assertEquals("SESSION_MISMATCH", reply.getString("code"))
        assertEquals("online", reply.getString("requestId"))
        assertFalse(MessageApiShadow.sent.toString().contains("secret-host-detail"))
        assertFalse(client.status().toString().contains("secret-host-detail"))
    }

    @Test
    fun legacyEcardUsesRawBase64ChunksWithinTheEntireUtf8Budget() {
        var image = "AA=="
        val client = client { method, args ->
            assertEquals("ecardRequest", method)
            assertTrue(args.isEmpty())
            mapOf("png" to image, "privateKey" to "secret-host-detail")
        }
        for (size in listOf(4, 2400, 2404, 6000, 131_072)) {
            image = if (size == 131_072) "A".repeat(size) else "A/+=".repeat(size / 4)
            MessageApiShadow.sent.clear()
            request(null, null, type = "ecard.req")
            val packets = MessageApiShadow.sent.map(::JSONObject)
            assertTrue(packets.isNotEmpty())
            assertTrue("Expected legacy packets at size $size", packets.all { it.optString("t") == "ecard.chunk" })
            assertTrue(packets.size <= 64)
            assertEquals(packets.indices.toList(), packets.map { it.getInt("seq") })
            for (packet in packets) {
                assertEquals(setOf("t", "seq", "total", "data"), packet.keys().asSequence().toSet())
                assertEquals("ecard.chunk", packet.getString("t"))
                assertEquals(packets.size, packet.getInt("total"))
                assertTrue(packet.toString().toByteArray(Charsets.UTF_8).size <= 2400)
            }
            assertEquals(image, packets.joinToString("") { it.getString("data") })
            assertEquals("sent", client.status()["onlinePhase"])
        }
        assertFalse(updates.toString().contains("secret-host-detail"))
        assertFalse(updates.toString().contains(image))
    }

    @Test
    fun invalidOrOversizedLegacyImageReturnsFixedUncorrelatedFailure() {
        var image = "A".repeat(131_073)
        val client = client { _, _ -> mapOf("png" to image) }
        for (next in listOf(image, "/".repeat(131_072), "", "secret-image-detail非base64")) {
            image = next
            MessageApiShadow.sent.clear()
            request(null, null, type = "ecard.req")
            val packet = JSONObject(MessageApiShadow.sent.single())
            assertEquals(setOf("t", "code", "error"), packet.keys().asSequence().toSet())
            assertEquals("ecard.snap", packet.getString("t"))
            assertEquals("ONLINE_CODE_UNAVAILABLE", packet.getString("code"))
        }
        assertFalse(client.status().toString().contains("secret-image-detail"))
    }

    @Test
    fun cancellingLegacyImageStopsRemainingChunksAndKeepsModernEnvelope() {
        val client = client { _, _ -> mapOf("png" to "A".repeat(6000),
            "generatedAt" to 10L, "expiresAt" to 20L) }
        MessageApiShadow.autoSend = false
        request(null, null, type = "ecard.req")
        val oldSend = MessageApiShadow.sendTasks.single()
        assertEquals("ecard.chunk", JSONObject(MessageApiShadow.sent.single()).getString("t"))
        MessageApiShadow.autoSend = true
        request(requestId = "modern", type = "ecard.req")
        val count = MessageApiShadow.sent.size
        oldSend.succeed(null)
        main.idle()
        assertEquals(count, MessageApiShadow.sent.size)
        val modern = MessageApiShadow.sent.drop(1).map(::JSONObject)
        assertTrue(modern.all { it.getString("t") == "ecard.snap.chunk" &&
            it.getString("requestId") == "modern" && it.toString().toByteArray().size <= 2400 })
        val reply = JSONObject(modern.joinToString("") { it.getString("data") })
        assertEquals("ecard.snap", reply.getString("t"))
        assertEquals("modern", reply.getString("requestId"))
        assertEquals(10L, reply.getLong("generatedAt"))
        assertEquals(20L, reply.getLong("expiresAt"))
        assertEquals("sent", client.status()["onlinePhase"])
    }
}
