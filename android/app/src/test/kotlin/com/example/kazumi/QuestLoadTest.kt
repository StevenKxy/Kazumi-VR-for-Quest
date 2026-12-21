package com.example.kazumi

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class QuestLoadTest {
    @Test fun readsAverageAndWorstCpuAndGpuPercentFromVrApi() {
        val sample = QuestLoad.parse(
            "FPS=72/72,Prd=22ms,CPU%=0.58(W0.63),GPU%=0.41,Temp=37.0C",
            42L,
        )
        assertEquals(63, sample?.cpu)
        assertEquals(41, sample?.gpu)
        assertEquals(63, sample?.peak)
        assertEquals(42L, sample?.at)
    }

    @Test fun ignoresMissingOrInvalidCounters() {
        assertNull(QuestLoad.parse("FPS=72,CPU%=0.55(W0.61)", 1L))
        assertNull(QuestLoad.parse("CPU%=3.0,GPU%=0.4", 1L))
    }
}
