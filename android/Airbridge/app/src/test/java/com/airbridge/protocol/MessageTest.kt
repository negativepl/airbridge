package com.airbridge.protocol

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageTest {

    @Test
    fun `encodes clipboard update to JSON`() {
        val msg = Message.ClipboardUpdate(
            sourceId = "550e8400-e29b-41d4-a716-446655440000",
            contentType = ContentType.PLAIN_TEXT,
            data = "Hello, world!",
            timestamp = 1712345678901L
        )
        val json = msg.toJson()
        val obj = JSONObject(json)
        assertEquals("clipboard_update", obj.getString("type"))
        assertEquals("550e8400-e29b-41d4-a716-446655440000", obj.getString("source_id"))
        assertEquals("text/plain", obj.getString("content_type"))
        assertEquals("Hello, world!", obj.getString("data"))
        assertEquals(1712345678901L, obj.getLong("timestamp"))
    }

    @Test
    fun `decodes clipboard update from JSON`() {
        val json = """{"type":"clipboard_update","source_id":"device-1","content_type":"text/html","data":"<b>bold</b>","timestamp":1712345678901}"""
        val msg = Message.fromJson(json) as Message.ClipboardUpdate
        assertEquals("device-1", msg.sourceId)
        assertEquals(ContentType.HTML, msg.contentType)
        assertEquals("<b>bold</b>", msg.data)
        assertEquals(1712345678901L, msg.timestamp)
    }

    @Test
    fun `clipboard request and response round trip`() {
        val request = Message.fromJson("""{"type":"clipboard_request","request_id":"r1"}""")
        assertEquals(Message.ClipboardRequest("r1"), request)

        val text = Message.ClipboardResponse("r1", "ok", text = "Zażółć", sensitive = true)
        assertEquals(text, Message.fromJson(text.toJson()))

        // Without a text neither field is sent, so none can be read as an empty clip.
        val locked = JSONObject(Message.ClipboardResponse("r1", "locked").toJson())
        assertEquals("locked", locked.getString("status"))
        assertFalse(locked.has("text"))
        assertFalse(locked.has("sensitive"))
    }

    @Test
    fun `clipboard update carries the open flag only when set`() {
        val link = JSONObject(Message.ClipboardUpdate("s", ContentType.PLAIN_TEXT, "https://x.pl", 1L, open = true).toJson())
        assertEquals(true, link.getBoolean("open"))
        val plain = JSONObject(Message.ClipboardUpdate("s", ContentType.PLAIN_TEXT, "text", 1L).toJson())
        assertEquals(false, plain.has("open"))
    }

    @Test
    fun `capture messages round-trip`() {
        val scan = Message.CaptureRequest("r1", scan = true)
        assertEquals(scan, Message.fromJson(scan.toJson()))
        assertEquals("photo", JSONObject(Message.CaptureRequest("r2", scan = false).toJson()).getString("mode"))
        val cancelled = Message.CaptureCancelled("r1")
        assertEquals(cancelled, Message.fromJson(cancelled.toJson()))
        val offer = Message.FileTransferOffer("t", "Skan.pdf", "application/pdf", 10L, captureId = "r1")
        assertEquals(offer, Message.fromJson(offer.toJson()))
        assertEquals(false, JSONObject(Message.FileTransferOffer("t", "a", "b", 1L).toJson()).has("capture_id"))
    }

    @Test
    fun `call messages round-trip`() {
        val incoming = Message.CallIncoming("0|com.samsung|1|null|10", "Jan Kowalski", canAnswer = true, canDecline = false)
        assertEquals(incoming, Message.fromJson(incoming.toJson()))
        val active = Message.CallActive("k")
        assertEquals(active, Message.fromJson(active.toJson()))
        val ended = Message.CallEnded("k")
        assertEquals(ended, Message.fromJson(ended.toJson()))
        val action = Message.CallAction("k", answer = true, moveHeadphones = true)
        assertEquals(action, Message.fromJson(action.toJson()))
        assertEquals("decline", JSONObject(Message.CallAction("k", answer = false, moveHeadphones = false).toJson()).getString("action"))
    }

    @Test
    fun `decodes file transfer start`() {
        val json = """{"type":"file_transfer_start","source_id":"device-1","transfer_id":"txfr-123","filename":"photo.jpg","mime_type":"image/jpeg","total_size":204800,"total_chunks":200,"timestamp":1712345678901}"""
        val msg = Message.fromJson(json) as Message.FileTransferStart
        assertEquals("txfr-123", msg.transferId)
        assertEquals(200, msg.totalChunks)
        assertEquals(204800L, msg.totalSize)
        assertEquals("photo.jpg", msg.filename)
    }

    @Test
    fun `decodes pair request`() {
        val json = """{"type":"pair_request","device_name":"Pixel 8 Pro","public_key":"MFkwEwYH","pairing_token":"a1b2c3"}"""
        val msg = Message.fromJson(json)
        assertTrue(msg is Message.PairRequest)
        assertEquals("pair_request", JSONObject(msg.toJson()).getString("type"))
    }

    @Test
    fun `MirrorStartRequest JSON round-trip`() {
        val msg = Message.MirrorStartRequest(token = "abc123")
        val decoded = Message.fromJson(msg.toJson())
        assertEquals(msg, decoded)
    }

    @Test
    fun `MirrorStop JSON round-trip`() {
        val msg = Message.MirrorStop
        val decoded = Message.fromJson(msg.toJson())
        assertEquals(msg, decoded)
    }

    @Test
    fun `MirrorError JSON round-trip`() {
        val msg = Message.MirrorError(reason = "permission_denied")
        val decoded = Message.fromJson(msg.toJson())
        assertEquals(msg, decoded)
    }

    @Test
    fun `roundtrip all message types`() {
        val messages: List<Message> = listOf(
            Message.ClipboardUpdate("src-1", ContentType.PLAIN_TEXT, "test", 1000L),
            Message.FileTransferStart("src-1", "tr-1", "file.txt", "text/plain", 1024L, 1, 1000L),
            Message.FileChunk("tr-1", 0, "SGVsbG8="),
            Message.FileChunkAck("tr-1", 0),
            Message.FileTransferComplete("tr-1", "abc123def456"),
            Message.PairRequest("My Phone", "pubkeyB64", "token123"),
            Message.PairResponse("My Mac", "pubkeyB64", true),
            Message.Ping(1000L),
            Message.Pong(1000L)
        )

        for (original in messages) {
            val json = original.toJson()
            val decoded = Message.fromJson(json)
            assertEquals(
                "Roundtrip failed for ${original::class.simpleName}",
                original::class,
                decoded::class
            )
        }
    }

    @Test
    fun `HeadphoneState JSON round-trip`() {
        val msg = Message.HeadphoneState(connected = true, address = "AA:BB:CC:DD:EE:FF", name = "Galaxy Buds3 Pro")
        val obj = JSONObject(msg.toJson())
        assertEquals("headphone_state", obj.getString("type"))
        assertTrue(obj.getBoolean("connected"))
        assertEquals("AA:BB:CC:DD:EE:FF", obj.getString("address"))
        assertEquals("Galaxy Buds3 Pro", obj.getString("name"))
        assertEquals(msg, Message.fromJson(msg.toJson()))
    }

    @Test
    fun `HeadphoneReleaseRequest JSON round-trip`() {
        val msg = Message.HeadphoneReleaseRequest(address = "AA:BB:CC:DD:EE:FF")
        val obj = JSONObject(msg.toJson())
        assertEquals("headphone_release_request", obj.getString("type"))
        assertEquals("AA:BB:CC:DD:EE:FF", obj.getString("address"))
        assertEquals(msg, Message.fromJson(msg.toJson()))
    }

    @Test
    fun `HeadphoneReleaseResponse omits null error and round-trips`() {
        val ok = Message.HeadphoneReleaseResponse(ok = true, error = null)
        assertFalse(JSONObject(ok.toJson()).has("error"))
        assertEquals(ok, Message.fromJson(ok.toJson()))
        val failed = Message.HeadphoneReleaseResponse(ok = false, error = "release_failed")
        assertEquals("release_failed", JSONObject(failed.toJson()).getString("error"))
        assertEquals(failed, Message.fromJson(failed.toJson()))
    }

    @Test
    fun `HeadphoneState without audioActive omits key and decodes to null`() {
        val msg = Message.HeadphoneState(connected = true, address = "AA:BB:CC:DD:EE:FF", name = "Galaxy Buds3 Pro")
        val obj = JSONObject(msg.toJson())
        assertFalse(obj.has("audio_active"))
        val decoded = Message.fromJson(msg.toJson()) as Message.HeadphoneState
        assertNull(decoded.audioActive)
        assertEquals(msg, decoded)
    }

    @Test
    fun `HeadphoneState with audioActive true round-trips`() {
        val msg = Message.HeadphoneState(
            connected = true,
            address = "AA:BB:CC:DD:EE:FF",
            name = "Galaxy Buds3 Pro",
            audioActive = true
        )
        val obj = JSONObject(msg.toJson())
        assertTrue(obj.getBoolean("audio_active"))
        val decoded = Message.fromJson(msg.toJson()) as Message.HeadphoneState
        assertEquals(true, decoded.audioActive)
        assertEquals(msg, decoded)
    }

    @Test
    fun `HeadphoneTakeoverRequest JSON round-trip`() {
        val msg = Message.HeadphoneTakeoverRequest
        val obj = JSONObject(msg.toJson())
        assertEquals("headphone_takeover_request", obj.getString("type"))
        assertEquals(msg, Message.fromJson(msg.toJson()))
    }

    @Test
    fun `FileTransferCancel JSON round-trip`() {
        val msg = Message.FileTransferCancel(transferId = "tr-42")
        val obj = JSONObject(msg.toJson())
        assertEquals("file_transfer_cancel", obj.getString("type"))
        assertEquals("tr-42", obj.getString("transfer_id"))
        assertEquals(msg, Message.fromJson(msg.toJson()))
    }

    @Test fun deviceInfoResponseIncludesChargingFields() {
        val info = DeviceInfo(
            name = "Galaxy", model = "SM", manufacturer = "Samsung",
            androidVersion = "16", sdkInt = 34,
            totalStorageBytes = 1, freeStorageBytes = 1,
            totalRamBytes = 1, freeRamBytes = 1, batteryPercent = 80,
            batteryCharging = true, chargeTimeRemainingMs = 4_800_000
        )
        val json = org.json.JSONObject(Message.DeviceInfoResponse(info).toJson())
        val obj = json.getJSONObject("info")
        assertEquals(true, obj.getBoolean("battery_charging"))
        assertEquals(4_800_000L, obj.getLong("charge_time_remaining_ms"))
    }

    @Test fun notificationPostedRoundTrip() {
        val msg = Message.NotificationPosted(
            packageName = "com.whatsapp", appName = "WhatsApp",
            title = "Mama", text = "Zadzwoń", timestamp = 1_700_000_000_000, appIcon = "QQ=="
        )
        val parsed = Message.fromJson(msg.toJson()) as Message.NotificationPosted
        assertEquals("com.whatsapp", parsed.packageName)
        assertEquals("WhatsApp", parsed.appName)
        assertEquals("Mama", parsed.title)
        assertEquals("Zadzwoń", parsed.text)
        assertEquals(1_700_000_000_000, parsed.timestamp)
        assertEquals("QQ==", parsed.appIcon)
    }

    @Test fun notificationPostedDefaultsWhenIconMissing() {
        val legacy = """{"type":"notification_posted","package_name":"a","app_name":"A","title":"t","text":"x","timestamp":1}"""
        val parsed = Message.fromJson(legacy) as Message.NotificationPosted
        assertEquals("", parsed.appIcon)
    }

    // auth_response mirror_port — phone-initiated screen sharing after every (re)connect.

    @Test fun authResponseCarriesMirrorPort() {
        val msg = Message.AuthResponse(accepted = true, reason = null, mirrorPort = 8767)
        val json = JSONObject(msg.toJson())
        assertEquals("auth_response", json.getString("type"))
        assertEquals(true, json.getBoolean("accepted"))
        assertEquals(8767, json.getInt("mirror_port"))
    }

    @Test fun authResponseRoundTripWithMirrorPort() {
        val msg = Message.AuthResponse(accepted = true, reason = null, mirrorPort = 8767)
        val decoded = Message.fromJson(msg.toJson()) as Message.AuthResponse
        assertEquals(8767, decoded.mirrorPort)
        assertEquals(true, decoded.accepted)
    }

    @Test fun authResponseLegacyWithoutMirrorPort() {
        val legacy = """{"type":"auth_response","accepted":true}"""
        val decoded = Message.fromJson(legacy) as Message.AuthResponse
        assertNull(decoded.mirrorPort)
        assertEquals(true, decoded.accepted)
    }

    // pair_response mirror_port — screen sharing right after pairing, before any reconnect.

    @Test fun pairResponseRoundTripWithMirrorPort() {
        val msg = Message.PairResponse("My Mac", "pubkeyB64", accepted = true, mirrorPort = 8767)
        assertEquals(8767, JSONObject(msg.toJson()).getInt("mirror_port"))
        val decoded = Message.fromJson(msg.toJson()) as Message.PairResponse
        assertEquals(8767, decoded.mirrorPort)
    }

    @Test fun pairResponseLegacyWithoutMirrorPort() {
        val legacy = """{"type":"pair_response","device_name":"My Mac","public_key":"pubkeyB64","accepted":true}"""
        val decoded = Message.fromJson(legacy) as Message.PairResponse
        assertNull(decoded.mirrorPort)
        assertEquals(true, decoded.accepted)
    }

    // protocol_version in the auth handshake — missing field means a v1 peer.

    @Test fun authRequestEncodesProtocolVersion() {
        val msg = Message.AuthRequest(publicKey = "pk==", signature = "sig==", timestamp = 42L)
        val json = JSONObject(msg.toJson())
        assertEquals(Message.PROTOCOL_VERSION, json.getInt("protocol_version"))
    }

    @Test fun authRequestRoundTripWithProtocolVersion() {
        val msg = Message.AuthRequest(publicKey = "pk==", signature = "sig==", timestamp = 42L, protocolVersion = 2)
        val decoded = Message.fromJson(msg.toJson()) as Message.AuthRequest
        assertEquals(msg, decoded)
    }

    @Test fun authRequestLegacyWithoutProtocolVersionDefaultsTo1() {
        val legacy = """{"type":"auth_request","public_key":"pk==","signature":"sig==","timestamp":42}"""
        val decoded = Message.fromJson(legacy) as Message.AuthRequest
        assertEquals(1, decoded.protocolVersion)
    }

    @Test fun authResponseLegacyWithoutProtocolVersionDefaultsTo1() {
        val legacy = """{"type":"auth_response","accepted":true}"""
        val decoded = Message.fromJson(legacy) as Message.AuthResponse
        assertEquals(1, decoded.protocolVersion)
    }

    @Test fun authResponseRoundTripWithProtocolVersion() {
        val msg = Message.AuthResponse(accepted = true, reason = null, mirrorPort = 8767, protocolVersion = 2)
        val decoded = Message.fromJson(msg.toJson()) as Message.AuthResponse
        assertEquals(msg, decoded)
    }

    // mac_info_response / mac_wallpaper_response — full payload serialization
    // (these used to drop everything but "type").

    @Test fun macInfoResponseRoundTrip() {
        val info = MacInfo(
            name = "MBP", model = "MacBook Pro", chip = "Apple M3 Pro",
            osVersion = "macOS 26.0", cpuCores = 12, cpuLoadPercent = 37,
            totalRamBytes = 18_000_000_000, usedRamBytes = 9_000_000_000,
            totalStorageBytes = 512_000_000_000, freeStorageBytes = 128_000_000_000,
            batteryPercent = 80, batteryCharging = true, onACPower = true,
            uptimeSeconds = 3600
        )
        val decoded = Message.fromJson(Message.MacInfoResponse(info).toJson()) as Message.MacInfoResponse
        assertEquals(info, decoded.info)
    }

    @Test fun macWallpaperResponseUsesImageKeyAndRoundTrips() {
        val msg = Message.MacWallpaperResponse(imageBase64 = "QkFTRTY0")
        val json = JSONObject(msg.toJson())
        assertEquals("QkFTRTY0", json.getString("image"))
        assertEquals(msg, Message.fromJson(msg.toJson()))
    }

    // Decoders added for symmetry — every type a side can emit can also be parsed.

    @Test fun folderStatsResponseRoundTrip() {
        val msg = Message.FolderStatsResponse(path = "DCIM/Camera", dirCount = 3, fileCount = 120, totalSize = 1_234_567L)
        assertEquals(msg, Message.fromJson(msg.toJson()))
    }

    @Test fun deviceInfoResponseRoundTrip() {
        val info = DeviceInfo(
            name = "Galaxy", model = "SM", manufacturer = "Samsung",
            androidVersion = "16", sdkInt = 34,
            totalStorageBytes = 1, freeStorageBytes = 1,
            totalRamBytes = 1, freeRamBytes = 1, batteryPercent = 80,
            batteryCharging = true, chargeTimeRemainingMs = 4_800_000
        )
        val decoded = Message.fromJson(Message.DeviceInfoResponse(info).toJson()) as Message.DeviceInfoResponse
        assertEquals(info, decoded.info)
    }

    @Test fun deviceInfoResponseRoundTripWithAccessories() {
        val info = DeviceInfo(
            name = "Pixel", model = "P", manufacturer = "Google",
            androidVersion = "17", sdkInt = 37,
            totalStorageBytes = 1, freeStorageBytes = 1,
            totalRamBytes = 1, freeRamBytes = 1, batteryPercent = 80,
            wearableName = "Pixel Watch", wearableBattery = 91,
            accessories = listOf(
                PhoneAccessory("a1", "Pixel Watch", "watch", 91),
                PhoneAccessory("b2", "Pad", "gamepad", 15)
            )
        )
        val decoded = Message.fromJson(Message.DeviceInfoResponse(info).toJson()) as Message.DeviceInfoResponse
        assertEquals(info, decoded.info)
    }

    // app_version — cross-device version parity hint (present + absent/legacy).

    @Test fun deviceInfoResponseRoundTripWithAppVersion() {
        val info = DeviceInfo(
            name = "Galaxy", model = "SM", manufacturer = "Samsung",
            androidVersion = "16", sdkInt = 34,
            totalStorageBytes = 1, freeStorageBytes = 1,
            totalRamBytes = 1, freeRamBytes = 1, batteryPercent = 80,
            appVersion = "2.7.6-beta"
        )
        val decoded = Message.fromJson(Message.DeviceInfoResponse(info).toJson()) as Message.DeviceInfoResponse
        assertEquals("2.7.6-beta", decoded.info.appVersion)
    }

    @Test fun deviceInfoResponseLegacyWithoutAppVersionDefaultsToEmpty() {
        val legacy = """{"type":"device_info_response","info":{"name":"G","model":"M","manufacturer":"S","android_version":"16","sdk_int":34,"total_storage_bytes":1,"free_storage_bytes":1,"total_ram_bytes":1,"free_ram_bytes":1,"battery_percent":80}}"""
        val decoded = Message.fromJson(legacy) as Message.DeviceInfoResponse
        assertEquals("", decoded.info.appVersion)
    }

    @Test fun macInfoResponseRoundTripWithAppVersion() {
        val info = MacInfo(
            name = "MBP", model = "MacBook Pro", chip = "Apple M3 Pro",
            osVersion = "macOS 26.0", cpuCores = 12, cpuLoadPercent = 37,
            totalRamBytes = 1, usedRamBytes = 1,
            totalStorageBytes = 1, freeStorageBytes = 1,
            batteryPercent = 80, batteryCharging = true, onACPower = true,
            uptimeSeconds = 3600, appVersion = "2.8.0-beta"
        )
        val decoded = Message.fromJson(Message.MacInfoResponse(info).toJson()) as Message.MacInfoResponse
        assertEquals("2.8.0-beta", decoded.info.appVersion)
    }

    @Test fun macInfoResponseCarriesChargeTime() {
        val info = MacInfo(
            name = "MBP", model = "MacBook Pro", chip = "Apple M3 Pro",
            osVersion = "macOS 26.0", cpuCores = 12, cpuLoadPercent = 37,
            totalRamBytes = 1, usedRamBytes = 1,
            totalStorageBytes = 1, freeStorageBytes = 1,
            batteryPercent = 80, batteryCharging = true, chargeTimeRemainingMs = 3_660_000,
            onACPower = true, uptimeSeconds = 3600
        )
        val decoded = Message.fromJson(Message.MacInfoResponse(info).toJson()) as Message.MacInfoResponse
        assertEquals(3_660_000L, decoded.info.chargeTimeRemainingMs)
    }

    @Test fun macInfoResponseLegacyWithoutChargeTimeDefaultsToMinusOne() {
        val legacy = """{"type":"mac_info_response","info":{"name":"MBP","model":"MacBook Pro","chip":"Apple M3 Pro","os_version":"macOS 26.0","cpu_cores":12,"total_ram_bytes":1,"used_ram_bytes":1,"total_storage_bytes":1,"free_storage_bytes":1,"battery_percent":80}}"""
        val decoded = Message.fromJson(legacy) as Message.MacInfoResponse
        assertEquals(-1L, decoded.info.chargeTimeRemainingMs)
    }

    /** The share sheet goes by this; a Mac that does not say opens links. */
    @Test fun macInfoResponseSaysWhetherLinksOpen() {
        fun opensLinks(field: String) = (Message.fromJson(
            """{"type":"mac_info_response","info":{"name":"MBP","model":"MacBook Pro","chip":"Apple M3 Pro","os_version":"macOS 26.0","cpu_cores":12,"total_ram_bytes":1,"used_ram_bytes":1,"total_storage_bytes":1,"free_storage_bytes":1,"battery_percent":80$field}}"""
        ) as Message.MacInfoResponse).info.opensLinks
        assertEquals(false, opensLinks(""","opens_links":false"""))
        assertEquals(true, opensLinks(""","opens_links":true"""))
        assertEquals(true, opensLinks(""))
    }

    @Test fun macInfoResponseLegacyWithoutAppVersionDefaultsToEmpty() {
        val legacy = """{"type":"mac_info_response","info":{"name":"MBP","model":"MacBook Pro","chip":"Apple M3 Pro","os_version":"macOS 26.0","cpu_cores":12,"total_ram_bytes":1,"used_ram_bytes":1,"total_storage_bytes":1,"free_storage_bytes":1,"battery_percent":80}}"""
        val decoded = Message.fromJson(legacy) as Message.MacInfoResponse
        assertEquals("", decoded.info.appVersion)
    }

    @Test fun wallpaperResponseRoundTrip() {
        val msg = Message.WallpaperResponse(imageBase64 = "QkFTRTY0")
        assertEquals(msg, Message.fromJson(msg.toJson()))
    }

    @Test fun macInfoAndWallpaperRequestsRoundTrip() {
        assertEquals(Message.MacInfoRequest, Message.fromJson(Message.MacInfoRequest.toJson()))
        assertEquals(Message.MacWallpaperRequest, Message.fromJson(Message.MacWallpaperRequest.toJson()))
    }

    @Test
    fun `live update round trip`() {
        val delivery = Message.LiveUpdate(
            key = "0|com.food|1", packageName = "com.food", appName = "Food", title = "Arrives in 4 min",
            text = "On its way", shortText = "4 min", progress = 0.81, appIcon = "AAAA"
        )
        assertEquals(delivery, Message.fromJson(delivery.toJson()))
        val timer = Message.LiveUpdate(
            key = "t", packageName = "com.clock", appName = "Clock", title = "Timer", text = "",
            timerAt = 1_798_890_000_000L, countsDown = true
        )
        assertEquals(timer, Message.fromJson(timer.toJson()))
        assertEquals(Message.LiveUpdateEnded("t"), Message.fromJson(Message.LiveUpdateEnded("t").toJson()))
    }
}
