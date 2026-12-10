package club.geekpie.techpie.integrations.xiaomi

import org.json.JSONObject

private const val MAX_PACKET_BYTES = 2400
private const val MAX_PAYLOAD_BYTES = 131_072
private const val MAX_PACKETS = 64

/** Keeps the existing .chunk protocol, bounding the entire encoded JSON packet. */
internal fun wearablePackets(
    payload: String, maxBytes: Int = MAX_PACKET_BYTES, transferId: String? = null, requestId: String? = null,
): List<ByteArray> {
    val encoded = payload.toByteArray(Charsets.UTF_8)
    require(encoded.size <= MAX_PAYLOAD_BYTES) { "Message is too large" }
    if (encoded.size <= maxBytes) return listOf(encoded)
    val type = JSONObject(payload).optString("t", "snap") + ".chunk"
    require(transferId == null || transferId.length in 1..100) { "Invalid transfer ID" }
    return chunkedPackets(payload, maxBytes) { seq, total, data ->
        val packet = JSONObject().put("t", type).put("seq", seq).put("total", total).put("data", data)
        if (transferId != null) packet.put("transferId", transferId).put("size", payload.length)
        if (requestId != null) packet.put("requestId", requestId)
        packet.toString().toByteArray(Charsets.UTF_8)
    }
}

/** Legacy peers join raw PNG base64, even for images that fit in a single packet. */
internal fun legacyEcardPackets(image: String): List<ByteArray> {
    require(image.isNotEmpty() && image.length <= MAX_PAYLOAD_BYTES)
    require(image.all { it in 'A'..'Z' || it in 'a'..'z' || it in '0'..'9' || it in "+/=" })
    return chunkedPackets(image, MAX_PACKET_BYTES) { seq, total, data ->
        JSONObject().put("t", "ecard.chunk").put("seq", seq).put("total", total).put("data", data)
            .toString().toByteArray(Charsets.UTF_8)
    }
}

private fun chunkedPackets(
    payload: String, maxBytes: Int, packet: (Int, Int, String) -> ByteArray,
): List<ByteArray> {
    val budget = maxBytes - packet(Int.MAX_VALUE, Int.MAX_VALUE, "").size
    require(budget >= 12) { "Message envelope is too large" }
    val chunks = mutableListOf<String>()
    // Measure the slash with and without a preceding <, excluding the surrounding quotes.
    val slashBytes = JSONObject.quote("/").length - 2
    val slashAfterAngleBytes = JSONObject.quote("</").length - 3
    var start = 0
    var pos = 0
    var size = 0
    while (pos < payload.length) {
        val codePoint = payload.codePointAt(pos)
        val end = pos + Character.charCount(codePoint)
        val cost = when (codePoint) {
            '/'.code -> if (pos > start && payload[pos - 1] == '<') slashAfterAngleBytes else slashBytes
            '"'.code, '\\'.code -> 2
            in 0x20..0x7e -> 1
            else -> JSONObject.quote(payload.substring(pos, end)).toByteArray(Charsets.UTF_8).size - 2
        }
        if (size + cost > budget) {
            chunks.add(payload.substring(start, pos))
            require(chunks.size < MAX_PACKETS) { "Message needs too many packets" }
            start = pos
            size = 0
        }
        size += cost
        pos = end
    }
    chunks.add(payload.substring(start))
    return chunks.mapIndexed { index, chunk ->
        packet(index, chunks.size, chunk).also { require(it.size <= maxBytes) { "Encoded packet is too large" } }
    }
}
