package com.airbridge.files

import org.junit.Assert.assertEquals
import org.junit.Test

class UprightImageTest {
    @Test fun scalesTheLongerSideDown() {
        assertEquals(400 to 300, fitWithin(4000, 3000, 400))
        assertEquals(300 to 400, fitWithin(3000, 4000, 400))
    }

    @Test fun neverUpAndNeverToNothing() {
        assertEquals(120 to 80, fitWithin(120, 80, 400))
        assertEquals(400 to 1, fitWithin(20_000, 10, 400))
    }
}
