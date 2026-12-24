package com.airbridge.device

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Test

class AccessoryTypeTest {
    private fun type(deviceClass: Int, name: String = "X") = DeviceInfoProvider.accessoryType(deviceClass, name)

    @Test fun watchByClassAndByName() {
        assertEquals("watch", type(0x0704))
        assertEquals("watch", type(0x1F00, "Pixel Watch 5"))
        assertEquals("other", type(0x1F00, "Band"))
    }

    @Test fun audio() {
        assertEquals("headphones", type(0x0404))
        assertEquals("headphones", type(0x0418))
        assertEquals("speaker", type(0x0414))
        assertEquals("speaker", type(0x0428))
        assertEquals("car", type(0x0420))
        assertEquals("car", type(0x0408))
    }

    @Test fun peripherals() {
        assertEquals("keyboard", type(0x0540))
        assertEquals("keyboard", type(0x05C0))
        assertEquals("mouse", type(0x0580))
        assertEquals("gamepad", type(0x0508))
        assertEquals("gamepad", type(0x0504))
        assertEquals("other", type(0x0500))
    }

    private fun bonded(address: String, name: String, type: String, battery: Int?, le: Boolean = false) =
        DeviceInfoProvider.BondedDevice(address, name, type, le, battery)

    @Test fun onlyDevicesThatReportABattery() {
        val list = DeviceInfoProvider.accessories(listOf(
            bonded("3", "Pad", "gamepad", 15), bonded("2", "Car", "car", null), bonded("1", "Watch", "watch", 91)))
        assertEquals(listOf("Watch" to 91, "Pad" to 15), list.map { it.name to it.battery })
    }

    @Test fun earbudsPairedAsSeveralDevicesAreOne() {
        val classic = bonded("9", "Buds", "headphones", 80)
        val partner = bonded("1", "Buds", "headphones", 70, le = true)
        val both = DeviceInfoProvider.accessories(listOf(partner, classic)).single()
        assertEquals(DeviceInfoProvider.accessoryId("9"), both.id)
        assertEquals(70, both.battery)
        val partnerOnly = DeviceInfoProvider.accessories(listOf(partner, classic.copy(battery = null))).single()
        assertEquals(both.id, partnerOnly.id)
        // Two pads of one model are two pads.
        assertEquals(2, DeviceInfoProvider.accessories(listOf(bonded("1", "Pad", "gamepad", 5), bonded("2", "Pad", "gamepad", 6))).size)
    }

    @Test fun idIsStableAndHidesTheAddress() {
        val id = DeviceInfoProvider.accessoryId("AA:BB:CC:DD:EE:FF")
        assertEquals(id, DeviceInfoProvider.accessoryId("AA:BB:CC:DD:EE:FF"))
        assertNotEquals(id, DeviceInfoProvider.accessoryId("AA:BB:CC:DD:EE:F0"))
        assertFalse(id.contains("AA", ignoreCase = false) || id.contains(":"))
    }
}
