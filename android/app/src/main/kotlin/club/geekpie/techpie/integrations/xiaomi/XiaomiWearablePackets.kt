package club.geekpie.techpie.integrations.xiaomi

import org.json.JSONObject

/** Keeps the existing .chunk protocol, bounding the entire encoded JSON packet. */
internal fun wearablePackets(
    payload: String, maxBytes: Int = 2400, transferId: String? = null, requestId: String? = null,
): List<ByteArray> {
    val encoded = payload.toByteArray(Charsets.UTF_8)
    require(encoded.size <= 131_072) { "Message is too large" }
    if (encoded.size <= maxBytes) return listOf(encoded)
    val type = JSONObject(payload).optString("t", "snap") + ".chunk"
    require(transferId == null || transferId.length in 1..100) { "Invalid transfer ID" }
    fun packet(seq: Int, total: Int, data: String): ByteArray {
        val packet = JSONObject().put("t", type).put("seq", seq).put("total", total).put("data", data)
        if (transferId != null) packet.put("transferId", transferId).put("size", payload.length)
        if (requestId != null) packet.put("requestId", requestId)
        return packet.toString().toByteArray(Charsets.UTF_8)
    }
    val budget = maxBytes - packet(Int.MAX_VALUE, Int.MAX_VALUE, "").size
    require(budget >= 12) { "Message envelope is too large" }
    val chunks = mutableListOf<String>()
    var start = 0
    var pos = 0
    var size = 0
    while (pos < payload.length) {
        val end = pos + Character.charCount(payload.codePointAt(pos))
        val text = payload.substring(pos, end)
        // Quoting each code point accounts for JSON escaping. Reserve the
        // optional extra slash escape in </ as well. Never split a surrogate.
        val cost = JSONObject.quote(text).toByteArray(Charsets.UTF_8).size - 2 +
            if (text == "/") 1 else 0
        if (size + cost > budget) {
            chunks.add(payload.substring(start, pos))
            start = pos
            size = 0
        }
        size += cost
        pos = end
    }
    chunks.add(payload.substring(start))
    require(chunks.size <= 64) { "Message needs too many packets" }
    return chunks.mapIndexed { index, chunk -> packet(index, chunks.size, chunk) }
}
