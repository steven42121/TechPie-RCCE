package club.geekpie.techpie.integrations.xiaomi

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class XiaomiMultiDisplayProbeTest {
    @Test
    fun probeReportsMiuiAvailabilityAndReadsBothFormFactorFlags() {
        val requested = mutableListOf<String>()
        val probe = XiaomiMultiDisplayProbe { method ->
            requested += method
            method != "isRearDevice"
        }

        assertTrue(probe.isMiuiOrHyperOs())
        assertTrue(probe.isFlipDevice())
        assertFalse(probe.isRearDevice())
        assertEquals(listOf("isMiuiOrHyperOs", "isFlipDevice", "isRearDevice"), requested)
    }

    @Test
    fun missingMiuiClassFallsBackToFalse() {
        val probe = XiaomiMultiDisplayProbe()

        assertFalse(probe.isMiuiOrHyperOs())
        assertFalse(probe.isFlipDevice())
        assertFalse(probe.isRearDevice())
    }
}
