package club.geekpie.techpie.integrations.xiaomi

import android.content.Context
import android.content.Intent
import com.xiaomi.xms.wearable.Status
import com.xiaomi.xms.wearable.Wearable
import com.xiaomi.xms.wearable.auth.Permission
import com.xiaomi.xms.wearable.exception.DeviceDisconnectedException
import com.xiaomi.xms.wearable.exception.PermissionDeniedException
import com.xiaomi.xms.wearable.exception.SignatureVerifyFailedException
import com.xiaomi.xms.wearable.service.OnServiceConnectionListener
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.withTimeout
import org.json.JSONObject
import java.util.UUID

/** Owns XMS discovery, permission, message IPC and cleanup; the host supplies snapshots. */
internal class XiaomiWearableClient(
    context: Context,
    private val requestSnapshot: suspend (String, Map<String, Any?>) -> Map<*, *>,
    private val onStateChanged: (Map<String, Any?>) -> Unit,
) {
    private val context = context.applicationContext
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var serviceSession: ServiceSession? = null
    private var messageSubscription: MessageSubscription? = null
    private var busy = false
    private var serviceConnected = false
    private var nodeId: String? = null
    private var nodeName: String? = null
    private var permissionGranted = false
    private var wearAppInstalled: Boolean? = null
    private var lastMessageAt: Long? = null
    private var lastPongAt: Long? = null
    private var lastError: String? = null
    private val sendMutex = Mutex()
    private var onlinePhase = "idle"
    private var onlineErrorCode: String? = null
    private var offlinePhase = "idle"
    private var offlineErrorCode: String? = null
    private val messages = ArrayDeque<String>()

    fun status(): Map<String, Any?> = mapOf(
        "serviceConnected" to serviceConnected,
        "nodeId" to nodeId,
        "nodeName" to nodeName,
        "permissionGranted" to permissionGranted,
        "wearAppInstalled" to wearAppInstalled,
        "lastError" to lastError,
        "lastMessageAt" to lastMessageAt,
        "lastPongAt" to lastPongAt,
        "messages" to messages.toList(),
        "onlinePhase" to onlinePhase,
        "onlineErrorCode" to onlineErrorCode,
        "offlinePhase" to offlinePhase,
        "offlineErrorCode" to offlineErrorCode,
    )

    /** Runs one explicit setting-page request; constructing this client is inert. */
    fun execute(
        method: String,
        onSuccess: (Map<String, Any?>) -> Unit,
        onError: (String, String) -> Unit,
        onNotImplemented: () -> Unit,
        expectedNodeId: String? = null,
    ) {
        val operation = if (method == "sendOfflineCredClear") "clearOfflineCredential" else method
        if (method !in METHODS) {
            onNotImplemented()
            return
        }
        if (!scope.isActive) {
            onError("DISCONNECTED", CONNECTION_CLOSED)
            return
        }
        if (operation == "clearOfflineCredential") {
            if (expectedNodeId == null || expectedNodeId != nodeId) {
                onError("DEVICE_MISMATCH", DEVICE_CHANGED)
                return
            }
            messageSubscription?.cancelOfflineRequest()
        }
        if (busy) {
            onError("BUSY", "请等待当前操作完成")
            return
        }
        busy = true
        // Channel method calls arrive on main. Start there so disconnect can
        // always cancel a request that has entered its try/finally block.
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            try {
                withTimeout(if (method == "requestPermission") PERMISSION_TIMEOUT_MS else REQUEST_TIMEOUT_MS) {
                    perform(operation, expectedNodeId)
                }
                if (operation == "clearOfflineCredential" || operation == "sendOfflineCred") requireExpectedNode(expectedNodeId)
                lastError = null
                val state = status()
                onStateChanged(state)
                onSuccess(state)
            } catch (_: TimeoutCancellationException) {
                failRequest(
                    "TIMEOUT",
                    if (method == "requestPermission") "通信授权等待超时，可重新申请授权"
                    else "小米运动健康未响应，请打开后重试",
                    onError, disconnect = method == "refresh",
                )
            } catch (_: CancellationException) {
                onError("DISCONNECTED", CONNECTION_CLOSED)
            } catch (_: DeviceDisconnectedException) {
                failRequest("DISCONNECTED", CONNECTION_CLOSED, onError, disconnect = true)
            } catch (_: PermissionDeniedException) {
                permissionGranted = false
                wearAppInstalled = null
                removeMessageListener()
                failRequest("PERMISSION_DENIED", "通信授权未获批准，可重新申请授权", onError)
            } catch (_: SignatureVerifyFailedException) {
                failRequest(
                    "SIGNATURE_NOT_REGISTERED",
                    "当前 APK 签名尚未通过小米穿戴平台注册校验（-6），请联系开发者",
                    onError,
                )
            } catch (_: CompanionUnavailable) {
                failRequest("SERVICE_UNAVAILABLE", "请先安装或启用小米运动健康，再重新连接", onError, disconnect = true)
            } catch (_: DeviceMismatch) {
                failRequest("DEVICE_MISMATCH", DEVICE_CHANGED, onError)
            } catch (error: OfflineReplyFailure) {
                failRequest(error.code, OFFLINE_ERRORS.getValue(error.code), onError)
            } catch (_: Exception) {
                failRequest(
                    "XMS_FAILED",
                    "小米穿戴通信失败，请检查配对和授权后重试",
                    onError, disconnect = method == "refresh",
                )
            } finally {
                busy = false
            }
        }
    }

    private fun failRequest(
        code: String, message: String, onError: (String, String) -> Unit, disconnect: Boolean = false,
    ) {
        if (disconnect) releaseConnection()
        lastError = message
        onStateChanged(status())
        onError(code, message)
    }

    private suspend fun perform(method: String, expectedNodeId: String?) {
        when (method) {
            "refresh" -> refresh()
            "requestPermission" -> {
                val id = requireNode()
                Wearable.getAuthApi(context)
                    .requestPermission(id, Permission.DEVICE_MANAGER, Permission.NOTIFY)
                    .awaitXiaomiTask()
                // Re-read the grant; a completed IPC is not proof of authorization.
                refreshPermission(id)
            }
            "sendTest" -> send(requireNode(), JSONObject().put("t", "ping").toString())
            "syncCachedData" -> {
                val subscription = requireAuthorizedSubscription()
                val week = requestSnapshot("scheduleRequest", mapOf("week" to true))
                send(subscription.nodeId, JSONObject(week).toString(), subscription = subscription)
                val assignments = requestSnapshot("assignmentsRequest", emptyMap())
                send(subscription.nodeId, JSONObject(assignments).toString(), subscription = subscription)
            }
            "clearOfflineCredential" -> {
                requireExpectedNode(expectedNodeId)
                val subscription = requireAuthorizedSubscription()
                send(subscription.nodeId, JSONObject().put("t", "offline.cred.clear").toString(),
                    subscription = subscription, expectedNodeId = expectedNodeId)
            }
            "sendOfflineCred" -> {
                requireExpectedNode(expectedNodeId)
                requireAuthorizedSubscription().sendOfflineCredential(expectedNodeId)
            }
            "sendNotification" -> {
                val delivery = Wearable.getNotifyApi(context)
                    .sendNotify(requireNode(), "TechPie 测试通知", "小米穿戴通信测试")
                    .awaitXiaomiTask()
                checkNotNull(delivery) { "手环未返回通知状态" }
                when (delivery.code) {
                    Status.RESULT_DISCONNECTED.code -> throw DeviceDisconnectedException(CONNECTION_CLOSED)
                    Status.RESULT_PERMISSION_DENIED.code -> throw PermissionDeniedException("Notification permission denied")
                    Status.RESULT_SIGNATURE_VERIFY_FAILED.code -> throw SignatureVerifyFailedException("Signature not registered")
                }
                check(delivery.isSuccess) { "手环拒绝了通知（status " + delivery.code + "）" }
            }
        }
    }

    private suspend fun refresh() {
        val available = COMPANION_PACKAGES.any { name ->
            context.packageManager.resolveService(
                Intent(XMS_SERVICE_ACTION).setPackage(name),
                0,
            )?.serviceInfo?.let { it.enabled && it.applicationInfo.enabled } == true
        }
        if (!available) throw CompanionUnavailable()
        if (serviceSession == null) {
            val session = ServiceSession()
            serviceSession = session
            Wearable.getServiceApi(context).registerServiceConnectionListener(session)
        }
        val node = Wearable.getNodeApi(context).getConnectedNodes().awaitXiaomiTask()?.firstOrNull()
        serviceConnected = true // A successful IPC also proves the service is connected.
        val id = node?.id?.takeIf { it.isNotBlank() }
        if (id == null) {
            clearNode()
            return
        }
        if (id != nodeId) clearNode()
        nodeId = id
        nodeName = node.name?.trim()
        refreshPermission(id)
    }

    private suspend fun refreshPermission(id: String) {
        permissionGranted = Wearable.getAuthApi(context)
            .checkPermission(id, Permission.DEVICE_MANAGER).awaitXiaomiTask() == true
        if (!permissionGranted) {
            wearAppInstalled = null
            removeMessageListener()
            return
        }
        wearAppInstalled = Wearable.getNodeApi(context).isWearAppInstalled(id).awaitXiaomiTask()
        if (wearAppInstalled != true) messageSubscription?.cancelOfflineRequest()
        if (messageSubscription == null) {
            val subscription = MessageSubscription(id)
            // Track the listener before awaiting so cleanup also covers a pending add.
            messageSubscription = subscription
            try {
                subscription.registration = XiaomiMessageListeners.add(context, id, subscription::receive)
            } catch (error: Exception) {
                removeMessageListener()
                throw error
            }
        }
    }

    private fun requireNode(): String = checkNotNull(nodeId) { "No wearable connected" }

    private fun requireExpectedNode(expectedNodeId: String?) {
        if (expectedNodeId == null || expectedNodeId != nodeId) throw DeviceMismatch()
    }

    private fun requireAuthorizedSubscription(): MessageSubscription {
        if (!permissionGranted) throw PermissionDeniedException("Permission required")
        return checkNotNull(messageSubscription?.takeIf { it.isCurrent() && wearAppInstalled == true }) {
            "Wearable app unavailable"
        }
    }

    private suspend fun send(
        id: String, payload: String, transferId: String? = null, requestId: String? = null,
        subscription: MessageSubscription? = messageSubscription,
        expectedNodeId: String? = null,
        legacyEcard: Boolean = false,
    ) = sendMutex.withLock {
        currentCoroutineContext().ensureActive()
        val packets = if (legacyEcard) legacyEcardPackets(payload)
            else wearablePackets(payload, transferId = transferId, requestId = requestId)
        for (packet in packets) {
            currentCoroutineContext().ensureActive()
            if (expectedNodeId != null) requireExpectedNode(expectedNodeId)
            if (id != nodeId || subscription == null || !subscription.isCurrent()) {
                throw CancellationException(CONNECTION_CLOSED)
            }
            try {
                Wearable.getMessageApi(context).sendMessage(id, packet).awaitXiaomiTask()
            } catch (error: PermissionDeniedException) {
                permissionGranted = false
                wearAppInstalled = null
                removeMessageListener()
                onStateChanged(status())
                throw error
            } catch (error: DeviceDisconnectedException) {
                releaseConnection()
                onStateChanged(status())
                throw error
            }
        }
        currentCoroutineContext().ensureActive()
        if (expectedNodeId != null) requireExpectedNode(expectedNodeId)
        if (subscription == null || !subscription.isCurrent()) throw CancellationException(CONNECTION_CLOSED)
    }

    /** Legacy peers join raw PNG base64, rather than fragments of an ecard.snap JSON. */
    private fun legacyEcardPackets(image: String): List<ByteArray> {
        require(image.isNotEmpty() && image.length <= 131_072)
        require(image.all { it in 'A'..'Z' || it in 'a'..'z' || it in '0'..'9' || it in "+/=" })
        fun packet(seq: Int, total: Int, data: String) = JSONObject()
            .put("t", "ecard.chunk").put("seq", seq).put("total", total).put("data", data)
            .toString().toByteArray(Charsets.UTF_8)
        // The old 2400-character slices exceed the IPC budget once wrapped.
        val budget = 2400 - packet(Int.MAX_VALUE, Int.MAX_VALUE, "").size
        val chunks = mutableListOf<String>()
        val slashCost = JSONObject.quote("/").toByteArray(Charsets.UTF_8).size - 2
        var start = 0
        var size = 0
        for (pos in image.indices) {
            val cost = if (image[pos] == '/') slashCost else 1
            if (size + cost > budget) {
                chunks.add(image.substring(start, pos))
                start = pos
                size = 0
            }
            size += cost
        }
        chunks.add(image.substring(start))
        require(chunks.size <= 64)
        return chunks.mapIndexed { seq, data -> packet(seq, chunks.size, data).also {
            require(it.size <= 2400)
        } }
    }

    private fun removeMessageListener() {
        val subscription = messageSubscription ?: return
        messageSubscription = null
        if (subscription.ecardPending() || onlinePhase in setOf("host", "send")) {
            onlinePhase = "cancelled"
            onlineErrorCode = null
        }
        subscription.cancelOfflineRequest()
        subscription.job.cancel()
        subscription.registration?.let(XiaomiMessageListeners::release)
    }

    private fun clearNode() {
        removeMessageListener()
        nodeId = null
        nodeName = null
        permissionGranted = false
        wearAppInstalled = null
    }

    private fun releaseConnection() {
        val session = serviceSession
        serviceSession = null
        serviceConnected = false
        clearNode()
        if (session != null) {
            runCatching { Wearable.getServiceApi(context).unregisterServiceConnectionListener(session) }
        }
        lastMessageAt = null
        lastPongAt = null
        messages.clear()
    }

    fun disconnect() {
        // Invalidate the subscription before cancellation unlocks a queued send.
        releaseConnection()
        scope.coroutineContext.cancelChildren()
        lastError = null
    }

    fun dispose() {
        disconnect()
        scope.cancel()
    }

    private inner class ServiceSession : OnServiceConnectionListener {
        override fun onServiceConnected() {
            scope.launch(Dispatchers.Main) {
                if (serviceSession !== this@ServiceSession) return@launch
                serviceConnected = true
                onStateChanged(status())
            }
        }

        override fun onServiceDisconnected() {
            // Let the vendor finish dispatching before unregistering its listener.
            scope.launch(Dispatchers.Main) {
                if (serviceSession !== this@ServiceSession) return@launch
                releaseConnection()
                scope.coroutineContext.cancelChildren()
                lastError = "小米运动健康已断开，请打开后重试"
                onStateChanged(status())
            }
        }
    }

    private inner class MessageSubscription(val nodeId: String) {
        val job = SupervisorJob(scope.coroutineContext[Job])
        var registration: XiaomiMessageListeners.Registration? = null
        private var ecardRequest: Job? = null
        private var ecardRequestId: String? = null
        private var offlineRequest: Job? = null
        private var offlineCompletion: CompletableDeferred<Unit>? = null
        private var offlineRequestId: String? = null
        private var offlineAccountScope: String? = null
        private var offlineRevision = 0L

        fun isCurrent(): Boolean = messageSubscription === this &&
            this@XiaomiWearableClient.nodeId == nodeId && permissionGranted

        fun ecardPending(): Boolean = ecardRequest?.isActive == true

        suspend fun sendOfflineCredential(expectedNodeId: String?) {
            requireExpectedNode(expectedNodeId)
            // A phone retry must not cancel the same device's in-flight wrist
            // request. Preserve its correlation and share its delivery result.
            val completion = if (offlineRequest?.isActive == true) {
                checkNotNull(offlineCompletion)
            } else {
                CompletableDeferred<Unit>().also { startOfflineCredential(null, null, it) }
            }
            try {
                completion.await()
                requireExpectedNode(expectedNodeId)
            } finally {
                if (!completion.isCompleted && offlineCompletion === completion) cancelOfflineRequest()
            }
        }

        fun cancelOfflineRequest() {
            offlineRevision++
            if (offlineRequest?.isActive == true || offlinePhase in setOf("host", "send")) {
                offlinePhase = "cancelled"
                offlineErrorCode = null
            }
            val request = offlineRequest
            val completion = offlineCompletion
            offlineRequest = null
            offlineCompletion = null
            offlineRequestId = null
            offlineAccountScope = null
            request?.cancel()
            completion?.cancel(CancellationException(CONNECTION_CLOSED))
        }

        fun receive(id: String, bytes: ByteArray) {
            scope.launch(job) {
                if (!isCurrent() || id != nodeId || bytes.size > MAX_MESSAGE_BYTES
                ) return@launch

                val payload = runCatching { JSONObject(String(bytes, Charsets.UTF_8)) }.getOrNull()
                    ?: return@launch
                val type = payload.optString("t")
                lastMessageAt = System.currentTimeMillis()
                if (type == "pong") lastPongAt = lastMessageAt
                // Diagnostics retain message kinds and sizes, never payloads or credentials.
                messages.addLast((type.takeIf { it in MESSAGE_KINDS } ?: "unknown") + " (" + bytes.size + " bytes)")
                if (messages.size > MAX_DIAGNOSTIC_MESSAGES) messages.removeFirst()
                onStateChanged(status())

                if (type == "ecard.req") {
                    requestEcard(id, payload)
                    return@launch
                }
                if (type == "offline.cred.req") {
                    requestOfflineCredential(payload)
                    return@launch
                }
                try {
                    withTimeoutOrNull(REQUEST_TIMEOUT_MS) { respond(id, type, payload) }
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    // A single reply failure should not stop the listener.
                }
            }
        }

        private fun requestEcard(id: String, payload: JSONObject) {
            val rawId = if (payload.has("requestId")) payload.opt("requestId") else null
            if (rawId != null && (rawId !is String || !REQUEST_ID.matches(rawId))) {
                scope.launch(job) { ecardError(id, null, "INVALID_REQUEST", "在线码请求无效") }
                return
            }
            val requestId = rawId as? String
            if (ecardRequest?.isActive == true && ecardRequestId == requestId) return
            ecardRequest?.cancel()
            ecardRequestId = requestId
            ecardRequest = scope.launch(job, start = CoroutineStart.LAZY) {
                try {
                    onlinePhase = "host"
                    onlineErrorCode = null
                    onStateChanged(status())
                    withTimeout(REQUEST_TIMEOUT_MS) {
                        val response = requestSnapshot(
                            "ecardRequest",
                            if (requestId == null) emptyMap() else mapOf("requestId" to requestId),
                        )
                        currentCoroutineContext().ensureActive()
                        if (!isCurrent()) throw CancellationException(CONNECTION_CLOSED)
                        // Allow only the online image envelope, never arbitrary host fields.
                        val reply = JSONObject().put("t", "ecard.snap")
                        if (response.containsKey("code") || response.containsKey("error")) {
                            check(!response.containsKey("png"))
                            val code = (response["code"] as? String)?.takeIf { it in ONLINE_ERRORS }
                                ?: "ONLINE_CODE_UNAVAILABLE"
                            ecardError(id, requestId, code, ONLINE_ERRORS.getValue(code))
                            return@withTimeout
                        }
                        for (key in listOf("png", "generatedAt", "expiresAt")) {
                            if (response.containsKey(key)) reply.put(key, response[key])
                        }
                        if (requestId != null) reply.put("requestId", requestId)
                        check(reply.opt("png") is String)
                        onlinePhase = "send"
                        onStateChanged(status())
                        if (requestId == null) {
                            send(id, reply.getString("png"), subscription = this@MessageSubscription, legacyEcard = true)
                        } else {
                            send(id, reply.toString(), transferId = UUID.randomUUID().toString(),
                                requestId = requestId, subscription = this@MessageSubscription)
                        }
                        onlinePhase = "sent"
                        onStateChanged(status())
                    }
                } catch (_: TimeoutCancellationException) {
                    ecardError(id, requestId, "TIMEOUT", "在线码获取超时，请重试")
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    ecardError(id, requestId, "ONLINE_CODE_UNAVAILABLE", "在线码暂不可用，请稍后重试")
                }
            }
            ecardRequest!!.start()
        }

        private suspend fun ecardError(id: String, requestId: String?, code: String, message: String) {
            if (!isCurrent()) return
            onlinePhase = "error"
            onlineErrorCode = code
            onStateChanged(status())
            withTimeoutOrNull(2_000L) {
                try {
                    val reply = JSONObject().put("t", "ecard.snap").put("code", code).put("error", message)
                    if (requestId != null) reply.put("requestId", requestId)
                    send(id, reply.toString())
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    // Disconnected/erroring peers cannot receive a failure response either.
                }
            }
        }

        private fun requestOfflineCredential(payload: JSONObject) {
            val legacy = !payload.has("requestId") && !payload.has("accountScope")
            val requestId = (payload.opt("requestId") as? String)?.takeIf(REQUEST_ID::matches)
            val accountScope = (payload.opt("accountScope") as? String)
                ?.takeIf { it.isNotBlank() && it.length <= 128 }
            if (!legacy && (requestId == null || accountScope == null)) {
                scope.launch(job) { offlineError(requestId, accountScope, "INVALID_REQUEST") }
                return
            }
            if (offlineRequest?.isActive == true &&
                offlineRequestId == requestId && offlineAccountScope == accountScope
            ) return
            startOfflineCredential(requestId, accountScope)
        }

        private fun startOfflineCredential(
            requestId: String?, accountScope: String?, completion: CompletableDeferred<Unit>? = null,
        ) {
            val legacy = requestId == null && accountScope == null
            cancelOfflineRequest()
            val revision = offlineRevision
            val result = completion ?: CompletableDeferred<Unit>()
            offlineCompletion = result
            offlineRequestId = requestId
            offlineAccountScope = accountScope
            offlineRequest = scope.launch(job, start = CoroutineStart.LAZY) {
                try {
                    withTimeout(REQUEST_TIMEOUT_MS) {
                        check(wearAppInstalled == true)
                        offlinePhase = "host"
                        offlineErrorCode = null
                        onStateChanged(status())
                        // accountScope is a correlation hint, not evidence of identity.
                        // Only the subscription's SDK node ID is trusted by the host.
                        val arguments = mutableMapOf<String, Any?>("nodeId" to nodeId)
                        if (!legacy) {
                            arguments["requestId"] = requestId
                            arguments["accountScope"] = accountScope
                        }
                        val response = requestSnapshot("offlineCredentialRequest", arguments)
                        currentCoroutineContext().ensureActive()
                        if (!isCurrent() || revision != offlineRevision) throw CancellationException(CONNECTION_CLOSED)
                        if (!legacy && (response["requestId"] != requestId || response["accountScope"] != accountScope)) {
                            throw OfflineReplyFailure("SESSION_MISMATCH")
                        }
                        val hasError = response.containsKey("code") || response.containsKey("error")
                        val hasCredential = OFFLINE_FIELDS.any(response::containsKey)
                        if (hasError) {
                            if (hasCredential) throw OfflineReplyFailure("INVALID_RESPONSE")
                            val code = (response["code"] as? String)?.takeIf { it in OFFLINE_ERRORS }
                                ?: "OFFLINE_CREDENTIAL_UNAVAILABLE"
                            throw OfflineReplyFailure(code)
                        }
                        if (!OFFLINE_FIELDS.all(response::containsKey) ||
                            !OFFLINE_STRING_FIELDS.all { (response[it] as? String)?.isNotBlank() == true } ||
                            response["checksum"] !is Number || response["expiresAt"] !is Number ||
                            (response["totalUses"] != null && response["totalUses"] !is Number)
                        ) throw OfflineReplyFailure("INVALID_RESPONSE")
                        val reply = JSONObject().put("t", "offline.cred")
                        if (!legacy) reply.put("requestId", requestId).put("accountScope", accountScope)
                        for (key in OFFLINE_FIELDS) reply.put(key, response[key] ?: JSONObject.NULL)
                        offlinePhase = "send"
                        onStateChanged(status())
                        send(nodeId, reply.toString(), transferId = UUID.randomUUID().toString(),
                            requestId = requestId, subscription = this@MessageSubscription)
                        offlinePhase = "sent"
                        onStateChanged(status())
                    }
                    result.complete(Unit)
                } catch (_: TimeoutCancellationException) {
                    if (revision == offlineRevision) offlineError(requestId, accountScope, "TIMEOUT")
                    result.completeExceptionally(OfflineReplyFailure("TIMEOUT"))
                } catch (error: CancellationException) {
                    result.cancel(error)
                    throw error
                } catch (error: OfflineReplyFailure) {
                    if (revision == offlineRevision) offlineError(requestId, accountScope, error.code)
                    result.completeExceptionally(error)
                } catch (_: Exception) {
                    if (revision == offlineRevision) offlineError(requestId, accountScope, "OFFLINE_CREDENTIAL_UNAVAILABLE")
                    result.completeExceptionally(OfflineReplyFailure("OFFLINE_CREDENTIAL_UNAVAILABLE"))
                } finally {
                    if (!result.isCompleted) result.cancel(CancellationException(CONNECTION_CLOSED))
                }
            }
            offlineRequest!!.start()
        }

        private suspend fun offlineError(requestId: String?, accountScope: String?, code: String) {
            if (!isCurrent()) return
            offlinePhase = "error"
            offlineErrorCode = code
            onStateChanged(status())
            withTimeoutOrNull(2_000L) {
                try {
                    val reply = JSONObject().put("t", "offline.cred")
                        .put("code", code).put("error", OFFLINE_ERRORS.getValue(code))
                    if (requestId != null) reply.put("requestId", requestId)
                    if (accountScope != null) reply.put("accountScope", accountScope)
                    send(nodeId, reply.toString(), subscription = this@MessageSubscription)
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    // No payloads or host exception text enter diagnostics.
                }
            }
        }
    }

    private suspend fun respond(id: String, type: String, payload: JSONObject) {
        val response = when (type) {
            "ping" -> JSONObject().put("t", "pong")
            "schedule.req" -> JSONObject(requestSnapshot(
                "scheduleRequest",
                mapOf(
                    "date" to payload.optString("date"),
                    "week" to payload.optBoolean("week", false),
                ),
            ))
            "assignments.req" -> JSONObject(requestSnapshot("assignmentsRequest", emptyMap()))
            else -> return
        }
        send(id, response.toString())
    }

    private class CompanionUnavailable : Exception()
    private class DeviceMismatch : Exception()
    private class OfflineReplyFailure(val code: String) : Exception()

    private companion object {
        const val CONNECTION_CLOSED = "小米穿戴连接已关闭"
        const val DEVICE_CHANGED = "设备已变化，请重新确认当前设备"
        const val REQUEST_TIMEOUT_MS = 8_000L
        const val PERMISSION_TIMEOUT_MS = 120_000L
        const val MAX_MESSAGE_BYTES = 16_384
        const val MAX_DIAGNOSTIC_MESSAGES = 20
        const val XMS_SERVICE_ACTION = "com.xiaomi.wearable.XMS_WEARABLE_SERVICE"
        val REQUEST_ID = Regex("[A-Za-z0-9._:-]{1,64}")
        val COMPANION_PACKAGES = listOf("com.mi.health", "com.xiaomi.wearable")
        val METHODS = setOf("refresh", "requestPermission", "sendTest", "sendNotification",
            "syncCachedData", "clearOfflineCredential", "sendOfflineCred", "sendOfflineCredClear")
        val MESSAGE_KINDS = setOf("ping", "pong", "ecard.req", "offline.cred.req",
            "schedule.req", "assignments.req")
        val OFFLINE_FIELDS = listOf("cardID", "privateKey", "pubX", "pubY", "authorInfo",
            "checksum", "expiresAt", "totalUses")
        val OFFLINE_STRING_FIELDS = listOf("cardID", "privateKey", "pubX", "pubY", "authorInfo")
        val OFFLINE_ERRORS = mapOf(
            "INVALID_REQUEST" to "离线授权请求无效",
            "INVALID_RESPONSE" to "离线授权响应无效，请重试",
            "SESSION_MISMATCH" to "账号或设备已变化，请重新获取离线授权",
            "ACCOUNT_MISMATCH" to "账号已变化，请重新同步账号",
            "DEVICE_MISMATCH" to "设备已变化，请重新确认离线授权",
            "CONSENT_REQUIRED" to "请先在手机手动确认离线授权",
            "OFFLINE_SYNC_DISABLED" to "请先在手机开启离线授权同步",
            "OFFLINE_CONSENT_REQUIRED" to "请先在手机手动确认离线授权",
            "OFFLINE_GRANT_REQUIRED" to "请先在手机校园卡页面开通或续期离线授权",
            "ACCOUNT_NOT_READY" to "请先在手机确认当前校园卡账号",
            "INVALID_CREDENTIAL" to "离线授权无效，请在手机检查后重试",
            "PAYLOAD_TOO_LARGE" to "离线授权数据过大，请在手机检查后重试",
            "OFFLINE_AUTHORIZATION_UNAVAILABLE" to "离线授权暂不可用，请稍后重试",
            "SERVICE_NOT_READY" to "请先打开手机设备设置页并完成通信授权",
            "TIMEOUT" to "离线授权获取超时，请重试",
            "OFFLINE_CREDENTIAL_UNAVAILABLE" to "离线授权暂不可用，请稍后重试",
        )
        val ONLINE_ERRORS = mapOf(
            "INVALID_REQUEST" to "在线码请求无效",
            "SESSION_MISMATCH" to "连接已变化，请重新获取在线码",
            "SERVICE_NOT_READY" to "请先打开手机设备设置页并完成通信授权",
            "TIMEOUT" to "在线码获取超时，请重试",
            "ONLINE_CODE_UNAVAILABLE" to "在线码暂不可用，请稍后重试",
        )
    }
}
