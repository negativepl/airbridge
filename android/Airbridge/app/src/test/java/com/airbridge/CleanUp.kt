package com.airbridge

/**
 * One step of a test's clean-up. It must not hide the test's own result or
 * keep the next step from running, whatever it throws: MockWebServer reports
 * a slow shutdown as an AssertionError, which is not an Exception.
 */
internal inline fun cleanUp(step: () -> Unit) {
    try {
        step()
    } catch (_: Throwable) {
        // The test is over; there is nothing left to check.
    }
}
