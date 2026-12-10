package club.geekpie.techpie.integrations.xiaomi

import android.app.Application
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28], application = Application::class)
class XiaomiWearablePacketsTest {
    @Test
    fun chineseEmojiAndEscapedDataFitTheUtf8PacketLimitAndRoundTrip() {
        val payload = JSONObject().put("t", "schedule.snap")
            .put("data", "中文📚\"\n\t\\</".repeat(900)).toString()
        val packets = wearablePackets(payload)
        assertTrue(packets.size > 1)
        val restored = packets.mapIndexed { index, bytes ->
            assertTrue("packet size ${bytes.size}", bytes.size <= 2400)
            val packet = JSONObject(String(bytes, Charsets.UTF_8))
            assertEquals("schedule.snap.chunk", packet.getString("t"))
            assertEquals(index, packet.getInt("seq"))
            assertEquals(packets.size, packet.getInt("total"))
            packet.getString("data")
        }.joinToString("")
        assertEquals(payload, restored)
    }

    @Test
    fun smallPayloadUsesTheUnchangedUnchunkedProtocol() {
        val payload = "{\"t\":\"ping\"}"
        assertEquals(payload, String(wearablePackets(payload).single(), Charsets.UTF_8))
    }

    @Test
    fun identifiedImageTransfersBudgetMetadataAndUseJavascriptStringLength() {
        val payload = JSONObject().put("t", "ecard.snap").put("png", "A".repeat(5000)).put("note", "📚").toString()
        val packets = wearablePackets(payload, transferId = "image-transfer")
        assertTrue(packets.size in 2..64)
        val joined = packets.map { bytes ->
            assertTrue(bytes.size <= 2400)
            val packet = JSONObject(String(bytes, Charsets.UTF_8))
            assertEquals("image-transfer", packet.getString("transferId"))
            assertEquals(payload.length, packet.getInt("size"))
            packet.getString("data")
        }.joinToString("")
        assertEquals(payload, joined)
    }

    @Test
    fun slashHeavyPayloadFitsWithoutDoubleCountingJsonEscapes() {
        val slashBytes = JSONObject.quote("/").length - 2
        val payload = """{"t":"snap","data":"${"/".repeat(125_000 / slashBytes)}"}"""
        val packets = wearablePackets(payload)
        assertTrue(packets.size in 2..64)
        assertTrue(packets.all { it.size <= 2400 })
        assertEquals(payload, packets.joinToString("") { JSONObject(String(it, Charsets.UTF_8)).getString("data") })
    }

    @Test(expected = IllegalArgumentException::class)
    fun oversizedLogicalPayloadIsRejectedBeforeSendingAnyPacket() {
        wearablePackets(JSONObject().put("t", "ecard.snap").put("png", "A".repeat(131_072)).toString())
    }

    @Test(expected = IllegalArgumentException::class)
    fun excessiveFragmentCountIsRejectedBeforeSendingAnyPacket() {
        wearablePackets(JSONObject().put("t", "ecard.snap").put("png", "A".repeat(10000)).toString(), maxBytes = 150, transferId = "image-transfer")
    }
}
