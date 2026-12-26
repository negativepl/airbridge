package com.airbridge.service

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ResumeReceiverTest {

    @Test
    fun `an update and a phone restart resume, other broadcasts do not`() {
        assertTrue(ResumeReceiver.isResumeAction("android.intent.action.MY_PACKAGE_REPLACED"))
        assertTrue(ResumeReceiver.isResumeAction("android.intent.action.BOOT_COMPLETED"))
        assertFalse(ResumeReceiver.isResumeAction("android.intent.action.SCREEN_ON"))
        assertFalse(ResumeReceiver.isResumeAction(null))
    }

    @Test
    fun `a paired phone resumes`() {
        assertTrue(ResumeReceiver.shouldResume(demo = false, hasPairedMac = true, stoppedByUser = false, autoConnect = true))
    }

    @Test
    fun `a phone disconnected by the user stays disconnected`() {
        assertFalse(ResumeReceiver.shouldResume(demo = false, hasPairedMac = true, stoppedByUser = true, autoConnect = true))
    }

    @Test
    fun `a phone without a paired Mac does not start the service`() {
        assertFalse(ResumeReceiver.shouldResume(demo = false, hasPairedMac = false, stoppedByUser = false, autoConnect = true))
    }

    @Test
    fun `the demo build never starts the service`() {
        assertFalse(ResumeReceiver.shouldResume(demo = true, hasPairedMac = true, stoppedByUser = false, autoConnect = true))
    }

    @Test
    fun `with connecting automatically off the app waits to be opened`() {
        assertFalse(ResumeReceiver.shouldResume(demo = false, hasPairedMac = true, stoppedByUser = false, autoConnect = false))
    }
}
