package club.geekpie.techpie.integrations.xiaomi

import org.junit.Assert.assertEquals
import org.junit.Test

class XiaomiFocusIntegrationTest {
    @Test
    fun focusSequenceIsStrictlyIncreasingAcrossRepeatedOrBackwardsClockValues() {
        assertEquals(10_000L, FocusSequence.next(9_000L, 10_000L))
        assertEquals(10_001L, FocusSequence.next(10_000L, 10_000L))
        assertEquals(10_002L, FocusSequence.next(10_001L, 9_000L))
    }
}
