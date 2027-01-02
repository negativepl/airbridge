import XCTest
@testable import Protocol

final class MessageTests: XCTestCase {

    // MARK: - Helpers

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return e
    }()

    private let decoder = JSONDecoder()

    private func encode(_ message: Message) throws -> [String: Any] {
        let data = try encoder.encode(message)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return json
    }

    private func decode(_ dict: [String: Any]) throws -> Message {
        let data = try JSONSerialization.data(withJSONObject: dict)
        return try decoder.decode(Message.self, from: data)
    }

    // MARK: - ClipboardUpdate Encode

    func testEncodeClipboardUpdate_hasCorrectType() throws {
        let msg = Message.clipboardUpdate(
            sourceId: "device-123",
            contentType: .plainText,
            data: "Hello, world!"
        )
        let json = try encode(msg)
        XCTAssertEqual(json["type"] as? String, "clipboard_update")
    }

    func testEncodeClipboardUpdate_hasSourceId() throws {
        let msg = Message.clipboardUpdate(
            sourceId: "device-abc",
            contentType: .plainText,
            data: "test"
        )
        let json = try encode(msg)
        XCTAssertEqual(json["source_id"] as? String, "device-abc")
    }

    func testEncodeClipboardUpdate_hasContentType() throws {
        let msg = Message.clipboardUpdate(
            sourceId: "device-123",
            contentType: .html,
            data: "<b>bold</b>"
        )
        let json = try encode(msg)
        XCTAssertEqual(json["content_type"] as? String, "text/html")
    }

    func testEncodeClipboardUpdate_hasData() throws {
        let msg = Message.clipboardUpdate(
            sourceId: "device-123",
            contentType: .plainText,
            data: "clipboard content"
        )
        let json = try encode(msg)
        XCTAssertEqual(json["data"] as? String, "clipboard content")
    }

    func testEncodeClipboardUpdate_hasTimestamp() throws {
        let before = Int64(Date().timeIntervalSince1970 * 1000)
        let msg = Message.clipboardUpdate(
            sourceId: "device-123",
            contentType: .plainText,
            data: "test"
        )
        // The timestamp is taken while encoding.
        let json = try encode(msg)
        let after = Int64(Date().timeIntervalSince1970 * 1000)
        let ts = json["timestamp"] as? Int64 ?? (json["timestamp"] as? Int).map(Int64.init) ?? -1
        XCTAssertGreaterThanOrEqual(ts, before)
        XCTAssertLessThanOrEqual(ts, after)
    }

    func testEncodeClipboardUpdate_plainTextContentType() throws {
        let msg = Message.clipboardUpdate(sourceId: "s", contentType: .plainText, data: "d")
        let json = try encode(msg)
        XCTAssertEqual(json["content_type"] as? String, "text/plain")
    }

    func testEncodeClipboardUpdate_pngContentType() throws {
        let msg = Message.clipboardUpdate(sourceId: "s", contentType: .png, data: "base64data")
        let json = try encode(msg)
        XCTAssertEqual(json["content_type"] as? String, "image/png")
    }

    // MARK: - ClipboardUpdate Decode

    func testDecodeClipboardUpdate_fromJSON() throws {
        let dict: [String: Any] = [
            "type": "clipboard_update",
            "source_id": "device-xyz",
            "content_type": "text/plain",
            "data": "decoded text",
            "timestamp": 1712345678901
        ]
        let msg = try decode(dict)
        guard case .clipboardUpdate(let sourceId, let contentType, let data, let open) = msg else {
            XCTFail("Expected clipboardUpdate, got \(msg)")
            return
        }
        XCTAssertEqual(sourceId, "device-xyz")
        XCTAssertEqual(contentType, .plainText)
        XCTAssertEqual(data, "decoded text")
        XCTAssertFalse(open, "an ordinary clipboard sync must not open anything")
    }

    func testCaptureMessages() throws {
        let request = try encode(.captureRequest(requestId: "r1", mode: "scan"))
        XCTAssertEqual(request["type"] as? String, "capture_request")
        XCTAssertEqual(request["request_id"] as? String, "r1")
        XCTAssertEqual(request["mode"] as? String, "scan")
        XCTAssertEqual(try decode(["type": "capture_cancelled", "request_id": "r1"]), .captureCancelled(requestId: "r1"))
        let offer = try decode(["type": "file_transfer_offer", "transfer_id": "t", "filename": "Skan.pdf",
                                "mime_type": "application/pdf", "file_size": 10, "capture_id": "r1"])
        XCTAssertEqual(offer, .fileTransferOffer(transferId: "t", filename: "Skan.pdf", mimeType: "application/pdf",
                                                 fileSize: 10, destinationDir: nil, captureId: "r1"))
    }

    func testClipboardRequestAndResponse() throws {
        let request = try encode(.clipboardRequest(requestId: "r1"))
        XCTAssertEqual(request["type"] as? String, "clipboard_request")
        XCTAssertEqual(request["request_id"] as? String, "r1")
        XCTAssertEqual(
            try decode(["type": "clipboard_response", "request_id": "r1", "status": "ok", "text": "Zażółć", "sensitive": true]),
            .clipboardResponse(requestId: "r1", status: "ok", text: "Zażółć", sensitive: true))
        XCTAssertEqual(
            try decode(["type": "clipboard_response", "request_id": "r1", "status": "locked"]),
            .clipboardResponse(requestId: "r1", status: "locked", text: nil, sensitive: false))
    }

    func testDecodeCallIncoming() throws {
        let msg = try decode([
            "type": "call_incoming", "call_id": "0|com.samsung.android.incallui|1|null|10",
            "caller": "Jan Kowalski", "can_answer": true, "can_decline": true
        ])
        XCTAssertEqual(msg, .callIncoming(callId: "0|com.samsung.android.incallui|1|null|10",
                                          caller: "Jan Kowalski", canAnswer: true, canDecline: true))
    }

    func testDecodeCallEnded() throws {
        XCTAssertEqual(try decode(["type": "call_ended", "call_id": "k"]), .callEnded(callId: "k"))
    }

    func testDecodeCallActive() throws {
        XCTAssertEqual(try decode(["type": "call_active", "call_id": "k"]), .callActive(callId: "k"))
    }

    func testEncodeCallAction() throws {
        let answer = try encode(.callAction(callId: "k", answer: true, moveHeadphones: true))
        XCTAssertEqual(answer["type"] as? String, "call_action")
        XCTAssertEqual(answer["call_id"] as? String, "k")
        XCTAssertEqual(answer["action"] as? String, "answer")
        XCTAssertEqual(answer["move_headphones"] as? Bool, true)
        let decline = try encode(.callAction(callId: "k", answer: false, moveHeadphones: false))
        XCTAssertEqual(decline["action"] as? String, "decline")
    }

    func testDecodeClipboardUpdate_openFlag() throws {
        let dict: [String: Any] = [
            "type": "clipboard_update",
            "source_id": "s",
            "content_type": "text/plain",
            "data": "https://example.com",
            "timestamp": 1,
            "open": true
        ]
        guard case .clipboardUpdate(_, _, let data, let open) = try decode(dict) else {
            XCTFail("Expected clipboardUpdate")
            return
        }
        XCTAssertEqual(data, "https://example.com")
        XCTAssertTrue(open)
    }

    func testDecodeClipboardUpdate_htmlContentType() throws {
        let dict: [String: Any] = [
            "type": "clipboard_update",
            "source_id": "s",
            "content_type": "text/html",
            "data": "<p>hello</p>",
            "timestamp": 1234567890
        ]
        let msg = try decode(dict)
        guard case .clipboardUpdate(_, let contentType, _, _) = msg else {
            XCTFail("Expected clipboardUpdate")
            return
        }
        XCTAssertEqual(contentType, .html)
    }

    // MARK: - FileTransferStart Encode

    func testEncodeFileTransferStart_hasCorrectType() throws {
        let msg = Message.fileTransferStart(
            sourceId: "device-1",
            transferId: "transfer-abc",
            filename: "photo.jpg",
            mimeType: "image/jpeg",
            totalSize: 204800,
            totalChunks: 200
        )
        let json = try encode(msg)
        XCTAssertEqual(json["type"] as? String, "file_transfer_start")
    }

    func testEncodeFileTransferStart_hasAllFields() throws {
        let msg = Message.fileTransferStart(
            sourceId: "src-001",
            transferId: "xfer-999",
            filename: "document.pdf",
            mimeType: "application/pdf",
            totalSize: 10240,
            totalChunks: 10
        )
        let json = try encode(msg)
        XCTAssertEqual(json["source_id"] as? String, "src-001")
        XCTAssertEqual(json["transfer_id"] as? String, "xfer-999")
        XCTAssertEqual(json["filename"] as? String, "document.pdf")
        XCTAssertEqual(json["mime_type"] as? String, "application/pdf")
        XCTAssertEqual(json["total_size"] as? Int, 10240)
        XCTAssertEqual(json["total_chunks"] as? Int, 10)
    }

    func testEncodeFileTransferStart_hasTimestamp() throws {
        let before = Int64(Date().timeIntervalSince1970 * 1000)
        let msg = Message.fileTransferStart(
            sourceId: "s",
            transferId: "t",
            filename: "f.txt",
            mimeType: "text/plain",
            totalSize: 100,
            totalChunks: 1
        )
        // The timestamp is taken while encoding.
        let json = try encode(msg)
        let after = Int64(Date().timeIntervalSince1970 * 1000)
        let ts = json["timestamp"] as? Int64 ?? (json["timestamp"] as? Int).map(Int64.init) ?? -1
        XCTAssertGreaterThanOrEqual(ts, before)
        XCTAssertLessThanOrEqual(ts, after)
    }

    // MARK: - PairRequest Encode

    func testEncodePairRequest_hasCorrectType() throws {
        let msg = Message.pairRequest(
            deviceName: "Pixel 8",
            publicKey: "base64key==",
            pairingToken: "token123"
        )
        let json = try encode(msg)
        XCTAssertEqual(json["type"] as? String, "pair_request")
    }

    func testEncodePairRequest_hasAllFields() throws {
        let msg = Message.pairRequest(
            deviceName: "My Phone",
            publicKey: "pubkey==",
            pairingToken: "abc123"
        )
        let json = try encode(msg)
        XCTAssertEqual(json["device_name"] as? String, "My Phone")
        XCTAssertEqual(json["public_key"] as? String, "pubkey==")
        XCTAssertEqual(json["pairing_token"] as? String, "abc123")
    }

    // MARK: - Round-trip Tests

    func testRoundTrip_clipboardUpdate() throws {
        let original = Message.clipboardUpdate(
            sourceId: "uuid-1",
            contentType: .plainText,
            data: "round trip text"
        )
        let data1 = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data1)
        let data2 = try encoder.encode(decoded)

        let json1 = try JSONSerialization.jsonObject(with: data1) as! [String: Any]
        let json2 = try JSONSerialization.jsonObject(with: data2) as! [String: Any]

        XCTAssertEqual(json1["type"] as? String, json2["type"] as? String)
        XCTAssertEqual(json1["source_id"] as? String, json2["source_id"] as? String)
        XCTAssertEqual(json1["content_type"] as? String, json2["content_type"] as? String)
        XCTAssertEqual(json1["data"] as? String, json2["data"] as? String)
    }

    func testRoundTrip_fileChunk() throws {
        let original = Message.fileChunk(
            transferId: "xfer-123",
            chunkIndex: 5,
            data: "SGVsbG8="
        )
        let data1 = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data1)
        let data2 = try encoder.encode(decoded)

        let json1 = try JSONSerialization.jsonObject(with: data1) as! [String: Any]
        let json2 = try JSONSerialization.jsonObject(with: data2) as! [String: Any]

        XCTAssertEqual(json1["type"] as? String, json2["type"] as? String)
        XCTAssertEqual(json1["transfer_id"] as? String, json2["transfer_id"] as? String)
        XCTAssertEqual(json1["chunk_index"] as? Int, json2["chunk_index"] as? Int)
        XCTAssertEqual(json1["data"] as? String, json2["data"] as? String)
    }

    func testRoundTrip_fileChunkAck() throws {
        let original = Message.fileChunkAck(transferId: "xfer-456", chunkIndex: 3)
        let data1 = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data1)
        let data2 = try encoder.encode(decoded)

        let json1 = try JSONSerialization.jsonObject(with: data1) as! [String: Any]
        let json2 = try JSONSerialization.jsonObject(with: data2) as! [String: Any]

        XCTAssertEqual(json1["type"] as? String, json2["type"] as? String)
        XCTAssertEqual(json1["transfer_id"] as? String, json2["transfer_id"] as? String)
        XCTAssertEqual(json1["chunk_index"] as? Int, json2["chunk_index"] as? Int)
    }

    func testRoundTrip_fileTransferComplete() throws {
        let original = Message.fileTransferComplete(
            transferId: "xfer-789",
            checksumSHA256: "abc123def456"
        )
        let data1 = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data1)
        let data2 = try encoder.encode(decoded)

        let json1 = try JSONSerialization.jsonObject(with: data1) as! [String: Any]
        let json2 = try JSONSerialization.jsonObject(with: data2) as! [String: Any]

        XCTAssertEqual(json1["type"] as? String, json2["type"] as? String)
        XCTAssertEqual(json1["transfer_id"] as? String, json2["transfer_id"] as? String)
        XCTAssertEqual(json1["checksum_sha256"] as? String, json2["checksum_sha256"] as? String)
    }

    func testRoundTrip_pairRequest() throws {
        let original = Message.pairRequest(
            deviceName: "Phone",
            publicKey: "key==",
            pairingToken: "tok"
        )
        let data1 = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data1)
        let data2 = try encoder.encode(decoded)

        let json1 = try JSONSerialization.jsonObject(with: data1) as! [String: Any]
        let json2 = try JSONSerialization.jsonObject(with: data2) as! [String: Any]

        XCTAssertEqual(json1["type"] as? String, json2["type"] as? String)
        XCTAssertEqual(json1["device_name"] as? String, json2["device_name"] as? String)
        XCTAssertEqual(json1["public_key"] as? String, json2["public_key"] as? String)
        XCTAssertEqual(json1["pairing_token"] as? String, json2["pairing_token"] as? String)
    }

    func testRoundTrip_pairResponse() throws {
        let original = Message.pairResponse(
            deviceName: "MacBook",
            publicKey: "mackey==",
            accepted: true,
            mirrorPort: 8767
        )
        let data1 = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data1)
        let data2 = try encoder.encode(decoded)

        let json1 = try JSONSerialization.jsonObject(with: data1) as! [String: Any]
        let json2 = try JSONSerialization.jsonObject(with: data2) as! [String: Any]

        XCTAssertEqual(json1["type"] as? String, json2["type"] as? String)
        XCTAssertEqual(json1["device_name"] as? String, json2["device_name"] as? String)
        XCTAssertEqual(json1["public_key"] as? String, json2["public_key"] as? String)
        XCTAssertEqual(json1["accepted"] as? Bool, json2["accepted"] as? Bool)
    }

    func testRoundTrip_ping() throws {
        let original = Message.ping(timestamp: 1712345678901)
        let data1 = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data1)
        let data2 = try encoder.encode(decoded)

        let json1 = try JSONSerialization.jsonObject(with: data1) as! [String: Any]
        let json2 = try JSONSerialization.jsonObject(with: data2) as! [String: Any]

        XCTAssertEqual(json1["type"] as? String, json2["type"] as? String)
        XCTAssertEqual(json1["timestamp"] as? Int, json2["timestamp"] as? Int)
    }

    func testRoundTrip_pong() throws {
        let original = Message.pong(timestamp: 1712345678901)
        let data1 = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data1)
        let data2 = try encoder.encode(decoded)

        let json1 = try JSONSerialization.jsonObject(with: data1) as! [String: Any]
        let json2 = try JSONSerialization.jsonObject(with: data2) as! [String: Any]

        XCTAssertEqual(json1["type"] as? String, json2["type"] as? String)
        XCTAssertEqual(json1["timestamp"] as? Int, json2["timestamp"] as? Int)
    }

    func testRoundTrip_fileTransferStart() throws {
        let original = Message.fileTransferStart(
            sourceId: "src",
            transferId: "xfr",
            filename: "file.zip",
            mimeType: "application/zip",
            totalSize: 99999,
            totalChunks: 100
        )
        let data1 = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data1)
        let data2 = try encoder.encode(decoded)

        let json1 = try JSONSerialization.jsonObject(with: data1) as! [String: Any]
        let json2 = try JSONSerialization.jsonObject(with: data2) as! [String: Any]

        XCTAssertEqual(json1["type"] as? String, json2["type"] as? String)
        XCTAssertEqual(json1["source_id"] as? String, json2["source_id"] as? String)
        XCTAssertEqual(json1["transfer_id"] as? String, json2["transfer_id"] as? String)
        XCTAssertEqual(json1["filename"] as? String, json2["filename"] as? String)
        XCTAssertEqual(json1["mime_type"] as? String, json2["mime_type"] as? String)
        XCTAssertEqual(json1["total_size"] as? Int, json2["total_size"] as? Int)
        XCTAssertEqual(json1["total_chunks"] as? Int, json2["total_chunks"] as? Int)
    }

    // MARK: - Decode specific message types

    func testDecodeFileChunk() throws {
        let dict: [String: Any] = [
            "type": "file_chunk",
            "transfer_id": "t-001",
            "chunk_index": 7,
            "data": "Y2h1bmtEYXRh"
        ]
        let msg = try decode(dict)
        guard case .fileChunk(let transferId, let chunkIndex, let data) = msg else {
            XCTFail("Expected fileChunk, got \(msg)")
            return
        }
        XCTAssertEqual(transferId, "t-001")
        XCTAssertEqual(chunkIndex, 7)
        XCTAssertEqual(data, "Y2h1bmtEYXRh")
    }

    func testDecodeFileChunkAck() throws {
        let dict: [String: Any] = [
            "type": "file_chunk_ack",
            "transfer_id": "t-002",
            "chunk_index": 3
        ]
        let msg = try decode(dict)
        guard case .fileChunkAck(let transferId, let chunkIndex) = msg else {
            XCTFail("Expected fileChunkAck, got \(msg)")
            return
        }
        XCTAssertEqual(transferId, "t-002")
        XCTAssertEqual(chunkIndex, 3)
    }

    func testDecodeFileTransferComplete() throws {
        let dict: [String: Any] = [
            "type": "file_transfer_complete",
            "transfer_id": "t-003",
            "checksum_sha256": "deadbeef"
        ]
        let msg = try decode(dict)
        guard case .fileTransferComplete(let transferId, let checksum) = msg else {
            XCTFail("Expected fileTransferComplete, got \(msg)")
            return
        }
        XCTAssertEqual(transferId, "t-003")
        XCTAssertEqual(checksum, "deadbeef")
    }

    func testDecodePairResponse() throws {
        let dict: [String: Any] = [
            "type": "pair_response",
            "device_name": "iMac",
            "public_key": "key123==",
            "accepted": false
        ]
        let msg = try decode(dict)
        guard case .pairResponse(let deviceName, let publicKey, let accepted, let mirrorPort) = msg else {
            XCTFail("Expected pairResponse, got \(msg)")
            return
        }
        XCTAssertEqual(deviceName, "iMac")
        XCTAssertEqual(publicKey, "key123==")
        XCTAssertFalse(accepted)
        // A phone or Mac from before the field existed sends none.
        XCTAssertNil(mirrorPort)
    }

    /// The mirror port travels with the pairing answer, so the phone can share
    /// its screen right after pairing instead of after the next reconnect.
    func testPairResponseCarriesMirrorPort() throws {
        let msg = Message.pairResponse(deviceName: "MacBook", publicKey: "mackey==", accepted: true, mirrorPort: 8767)
        let data = try encoder.encode(msg)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["mirror_port"] as? Int, 8767)
        XCTAssertEqual(try decoder.decode(Message.self, from: data), msg)
    }

    func testDecodePing() throws {
        let dict: [String: Any] = [
            "type": "ping",
            "timestamp": 9999999
        ]
        let msg = try decode(dict)
        guard case .ping(let ts) = msg else {
            XCTFail("Expected ping, got \(msg)")
            return
        }
        XCTAssertEqual(ts, 9999999)
    }

    func testDecodePong() throws {
        let dict: [String: Any] = [
            "type": "pong",
            "timestamp": 8888888
        ]
        let msg = try decode(dict)
        guard case .pong(let ts) = msg else {
            XCTFail("Expected pong, got \(msg)")
            return
        }
        XCTAssertEqual(ts, 8888888)
    }

    // MARK: - DeviceInfo Charging Fields

    func testDeviceInfoChargingRoundTrip() throws {
        let info = DeviceInfo(name: "Galaxy", model: "SM", manufacturer: "Samsung",
                              androidVersion: "16", sdkInt: 34,
                              totalStorageBytes: 1, freeStorageBytes: 1,
                              totalRamBytes: 1, freeRamBytes: 1, batteryPercent: 80,
                              batteryCharging: true, chargeTimeRemainingMs: 4_800_000)
        let data = try JSONEncoder().encode(info)
        let decoded = try JSONDecoder().decode(DeviceInfo.self, from: data)
        XCTAssertEqual(decoded.batteryCharging, true)
        XCTAssertEqual(decoded.chargeTimeRemainingMs, 4_800_000)
    }

    func testDeviceInfoLegacyDecodeDefaults() throws {
        let legacy = #"""
        {"name":"G","model":"M","manufacturer":"S","android_version":"16","sdk_int":34,"total_storage_bytes":1,"free_storage_bytes":1,"total_ram_bytes":1,"free_ram_bytes":1,"battery_percent":80}
        """#
        let decoded = try JSONDecoder().decode(DeviceInfo.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.batteryCharging, false)
        XCTAssertEqual(decoded.chargeTimeRemainingMs, -1)
        XCTAssertNil(decoded.appVersion)
    }

    // MARK: - DeviceInfo / MacInfo app_version (cross-device version parity)

    func testDeviceInfoDecodesAppVersionWhenPresent() throws {
        let json = #"""
        {"name":"G","model":"M","manufacturer":"S","android_version":"16","sdk_int":34,"total_storage_bytes":1,"free_storage_bytes":1,"total_ram_bytes":1,"free_ram_bytes":1,"battery_percent":80,"app_version":"2.8.0-beta"}
        """#
        let decoded = try JSONDecoder().decode(DeviceInfo.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.appVersion, "2.8.0-beta")
    }

    func testDeviceInfoAppVersionRoundTrip() throws {
        let info = DeviceInfo(name: "Galaxy", model: "SM", manufacturer: "Samsung",
                              androidVersion: "16", sdkInt: 34,
                              totalStorageBytes: 1, freeStorageBytes: 1,
                              totalRamBytes: 1, freeRamBytes: 1, batteryPercent: 80,
                              appVersion: "2.7.6-beta")
        let data = try JSONEncoder().encode(info)
        let decoded = try JSONDecoder().decode(DeviceInfo.self, from: data)
        XCTAssertEqual(decoded.appVersion, "2.7.6-beta")
    }

    func testMacInfoLegacyDecodeWithoutAppVersion() throws {
        let legacy = #"""
        {"name":"MBP","model":"MacBook Pro","chip":"Apple M3 Pro","os_version":"macOS 26.0","cpu_cores":12,"total_ram_bytes":1,"used_ram_bytes":1,"total_storage_bytes":1,"free_storage_bytes":1,"battery_percent":80}
        """#
        let decoded = try JSONDecoder().decode(MacInfo.self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.appVersion)
    }

    func testMacInfoAppVersionRoundTrip() throws {
        let info = MacInfo(name: "MBP", model: "MacBook Pro", chip: "Apple M3 Pro",
                           osVersion: "macOS 26.0", cpuCores: 12, cpuLoadPercent: 37,
                           totalRamBytes: 1, usedRamBytes: 1,
                           totalStorageBytes: 1, freeStorageBytes: 1,
                           batteryPercent: 80, batteryCharging: true, onACPower: true,
                           uptimeSeconds: 3600, appVersion: "2.8.0-beta")
        let data = try JSONEncoder().encode(info)
        let decoded = try JSONDecoder().decode(MacInfo.self, from: data)
        XCTAssertEqual(decoded.appVersion, "2.8.0-beta")
    }

    func testVersionBaseStripsSuffix() {
        XCTAssertEqual(versionBase("2.8.0-beta"), "2.8.0")
        XCTAssertEqual(versionBase("2.8.0"), "2.8.0")
        XCTAssertEqual(versionBase("2.7.6-beta"), "2.7.6")
    }

    // MARK: - Mirror Message Round-trips

    func testRoundTrip_mirrorStartRequest() throws {
        let original = Message.mirrorStartRequest(token: "abc123")
        let data = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data)
        guard case .mirrorStartRequest(let token) = decoded else {
            XCTFail("Expected mirrorStartRequest, got \(decoded)")
            return
        }
        XCTAssertEqual(token, "abc123")
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["type"] as? String, "mirror_start_request")
        XCTAssertEqual(json["token"] as? String, "abc123")
    }

    func testRoundTrip_mirrorStop() throws {
        let original = Message.mirrorStop
        let data = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data)
        guard case .mirrorStop = decoded else {
            XCTFail("Expected mirrorStop, got \(decoded)")
            return
        }
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["type"] as? String, "mirror_stop")
    }

    func testRoundTrip_mirrorError() throws {
        let original = Message.mirrorError(reason: "permission_denied")
        let data = try encoder.encode(original)
        let decoded = try decoder.decode(Message.self, from: data)
        guard case .mirrorError(let reason) = decoded else {
            XCTFail("Expected mirrorError, got \(decoded)")
            return
        }
        XCTAssertEqual(reason, "permission_denied")
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["type"] as? String, "mirror_error")
        XCTAssertEqual(json["reason"] as? String, "permission_denied")
    }

    func testNotificationPostedRoundTrip() throws {
        let msg = Message.notificationPosted(packageName: "com.whatsapp", appName: "WhatsApp",
                                             title: "Mama", text: "Zadzwoń",
                                             timestamp: 1_700_000_000_000, appIcon: "QQ==",
                                             notificationKey: "k1", canReply: true)
        let data = try JSONEncoder().encode(msg)
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: data), msg)
    }

    func testNotificationPostedLegacyNoIcon() throws {
        let legacy = #"{"type":"notification_posted","package_name":"a","app_name":"A","title":"t","text":"x","timestamp":1}"#
        let decoded = try JSONDecoder().decode(Message.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded, .notificationPosted(packageName: "a", appName: "A", title: "t", text: "x", timestamp: 1, appIcon: "", notificationKey: "", canReply: false))
    }

    // MARK: - authResponse mirror_port (phone-initiated screen sharing)

    func testAuthResponseAcceptedCarriesMirrorPort() throws {
        let msg = Message.authResponse(accepted: true, reason: nil, mirrorPort: 8767, protocolVersion: ProtocolConstants.version)
        let json = try encode(msg)
        XCTAssertEqual(json["type"] as? String, "auth_response")
        XCTAssertEqual(json["accepted"] as? Bool, true)
        XCTAssertEqual(json["mirror_port"] as? Int, 8767)
    }

    func testAuthResponseRoundTrip_withMirrorPort() throws {
        let msg = Message.authResponse(accepted: true, reason: nil, mirrorPort: 8767, protocolVersion: ProtocolConstants.version)
        let data = try JSONEncoder().encode(msg)
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: data), msg)
    }

    func testAuthResponseRejected_omitsMirrorPort() throws {
        let msg = Message.authResponse(accepted: false, reason: "not_paired", mirrorPort: nil, protocolVersion: ProtocolConstants.version)
        let json = try encode(msg)
        XCTAssertNil(json["mirror_port"])
        let data = try JSONEncoder().encode(msg)
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: data), msg)
    }

    func testAuthResponseLegacy_noMirrorPort() throws {
        let legacy = #"{"type":"auth_response","accepted":true}"#
        let decoded = try JSONDecoder().decode(Message.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded, .authResponse(accepted: true, reason: nil, mirrorPort: nil, protocolVersion: 1))
    }

    // MARK: - protocol_version in the auth handshake

    func testAuthRequestEncodesProtocolVersion() throws {
        let msg = Message.authRequest(publicKey: "pk==", signature: "sig==", timestamp: 1_700_000_000_000, protocolVersion: ProtocolConstants.version)
        let json = try encode(msg)
        XCTAssertEqual(json["type"] as? String, "auth_request")
        XCTAssertEqual(json["protocol_version"] as? Int, ProtocolConstants.version)
    }

    func testAuthRequestRoundTrip_withProtocolVersion() throws {
        let msg = Message.authRequest(publicKey: "pk==", signature: "sig==", timestamp: 42, protocolVersion: 2)
        let data = try JSONEncoder().encode(msg)
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: data), msg)
    }

    func testAuthRequestLegacy_noProtocolVersion_defaultsTo1() throws {
        let legacy = #"{"type":"auth_request","public_key":"pk==","signature":"sig==","timestamp":42}"#
        let decoded = try JSONDecoder().decode(Message.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded, .authRequest(publicKey: "pk==", signature: "sig==", timestamp: 42, protocolVersion: 1))
    }

    func testAuthResponseEncodesProtocolVersion() throws {
        let msg = Message.authResponse(accepted: true, reason: nil, mirrorPort: nil, protocolVersion: ProtocolConstants.version)
        let json = try encode(msg)
        XCTAssertEqual(json["protocol_version"] as? Int, ProtocolConstants.version)
    }

    // MARK: - macInfoResponse / macWallpaperResponse payloads

    func testMacInfoResponseRoundTrip() throws {
        let info = MacInfo(name: "MBP", model: "MacBook Pro", chip: "Apple M3 Pro",
                           osVersion: "macOS 26.0", cpuCores: 12, cpuLoadPercent: 37,
                           totalRamBytes: 18_000_000_000, usedRamBytes: 9_000_000_000,
                           totalStorageBytes: 512_000_000_000, freeStorageBytes: 128_000_000_000,
                           batteryPercent: 80, batteryCharging: true, onACPower: true,
                           uptimeSeconds: 3600)
        let msg = Message.macInfoResponse(info: info)
        let data = try JSONEncoder().encode(msg)
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: data), msg)
    }

    /// The phone words its share sheet by this; a Mac that does not say opens links.
    func testMacInfoSaysWhetherLinksOpen() throws {
        let info = MacInfo(name: "MBP", model: "MacBook Pro", chip: "Apple M3 Pro",
                           osVersion: "macOS 26.0", cpuCores: 12, cpuLoadPercent: 37,
                           totalRamBytes: 1, usedRamBytes: 1, totalStorageBytes: 1, freeStorageBytes: 1,
                           batteryPercent: 80, batteryCharging: true, onACPower: true,
                           uptimeSeconds: 3600, opensLinks: false)
        var fields = try XCTUnwrap(encode(.macInfoResponse(info: info))["info"] as? [String: Any])
        XCTAssertEqual(fields["opens_links"] as? Bool, false)
        func decoded() throws -> MacInfo {
            try JSONDecoder().decode(MacInfo.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        XCTAssertFalse(try decoded().opensLinks)
        fields["opens_links"] = nil
        XCTAssertTrue(try decoded().opensLinks)
    }

    func testMacWallpaperResponseUsesImageKey() throws {
        let msg = Message.macWallpaperResponse(imageBase64: "QkFTRTY0")
        let json = try encode(msg)
        XCTAssertEqual(json["type"] as? String, "mac_wallpaper_response")
        XCTAssertEqual(json["image"] as? String, "QkFTRTY0")
        let data = try JSONEncoder().encode(msg)
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: data), msg)
    }

    // MARK: - QRPayload

    func testQRPayloadCarriesCertFingerprint() throws {
        let payload = QRPayload(host: "1.2.3.4", port: 8765,
                                publicKey: "cGs=", pairingToken: "tok",
                                certFingerprint: "ab12")
        let data = try JSONEncoder().encode(payload)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["cert_fingerprint"] as? String, "ab12")
        let decoded = try JSONDecoder().decode(QRPayload.self, from: data)
        XCTAssertEqual(decoded.certFingerprint, "ab12")
    }

    // MARK: - Headphone handoff

    func testHeadphoneStateRoundTrip() throws {
        let msg = Message.headphoneState(connected: true, address: "AA:BB:CC:DD:EE:FF", name: "Galaxy Buds3 Pro", audioActive: nil)
        let json = try encode(msg)
        XCTAssertEqual(json["type"] as? String, "headphone_state")
        XCTAssertEqual(json["connected"] as? Bool, true)
        XCTAssertEqual(json["address"] as? String, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(json["name"] as? String, "Galaxy Buds3 Pro")
        XCTAssertEqual(try decode(json), msg)
    }

    func testHeadphoneStateWithoutAudioActiveOmitsKeyAndDecodesToNil() throws {
        let msg = Message.headphoneState(connected: true, address: "AA:BB:CC:DD:EE:FF", name: "Galaxy Buds3 Pro", audioActive: nil)
        let json = try encode(msg)
        XCTAssertNil(json["audio_active"])
        guard case let .headphoneState(_, _, _, audioActive) = try decode(json) else {
            return XCTFail("expected headphoneState")
        }
        XCTAssertNil(audioActive)
        XCTAssertEqual(try decode(json), msg)
    }

    func testHeadphoneStateWithAudioActiveTrueRoundTrips() throws {
        let msg = Message.headphoneState(connected: true, address: "AA:BB:CC:DD:EE:FF", name: "Galaxy Buds3 Pro", audioActive: true)
        let json = try encode(msg)
        XCTAssertEqual(json["audio_active"] as? Bool, true)
        guard case let .headphoneState(_, _, _, audioActive) = try decode(json) else {
            return XCTFail("expected headphoneState")
        }
        XCTAssertEqual(audioActive, true)
        XCTAssertEqual(try decode(json), msg)
    }

    func testHeadphoneTakeoverRequestRoundTrip() throws {
        let msg = Message.headphoneTakeoverRequest
        let json = try encode(msg)
        XCTAssertEqual(json["type"] as? String, "headphone_takeover_request")
        XCTAssertEqual(try decode(json), msg)
    }

    func testFileTransferCancelRoundTrip() throws {
        let msg = Message.fileTransferCancel(transferId: "tr-42")
        let json = try encode(msg)
        XCTAssertEqual(json["type"] as? String, "file_transfer_cancel")
        XCTAssertEqual(json["transfer_id"] as? String, "tr-42")
        XCTAssertEqual(try decode(json), msg)
    }

    func testHeadphoneReleaseRequestRoundTrip() throws {
        let msg = Message.headphoneReleaseRequest(address: "AA:BB:CC:DD:EE:FF")
        let json = try encode(msg)
        XCTAssertEqual(json["type"] as? String, "headphone_release_request")
        XCTAssertEqual(json["address"] as? String, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(try decode(json), msg)
    }

    func testHeadphoneReleaseResponseOmitsNilError() throws {
        let msg = Message.headphoneReleaseResponse(ok: true, error: nil)
        let json = try encode(msg)
        XCTAssertEqual(json["type"] as? String, "headphone_release_response")
        XCTAssertEqual(json["ok"] as? Bool, true)
        XCTAssertNil(json["error"])
        XCTAssertEqual(try decode(json), msg)
        let failed = Message.headphoneReleaseResponse(ok: false, error: "release_failed")
        XCTAssertEqual(try decode(try encode(failed)), failed)
    }

    /// As the phone writes them: what an update does not have is left out.
    func testLiveUpdateFromThePhone() throws {
        let json = """
        {"type":"live_update","notification_key":"0|com.food|1","package_name":"com.food","app_name":"Food",\
        "title":"Arrives in 4 min","text":"On its way","short_text":"4 min","progress":0.81,"app_icon":"AAAA"}
        """
        let update = LiveUpdate(key: "0|com.food|1", packageName: "com.food", appName: "Food", title: "Arrives in 4 min",
                                text: "On its way", shortText: "4 min", progress: 0.81, appIcon: "AAAA")
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: Data(json.utf8)), .liveUpdate(update))
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(Message.liveUpdate(update))), .liveUpdate(update))
        let end = #"{"type":"live_update_ended","notification_key":"0|com.food|1"}"#
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: Data(end.utf8)), .liveUpdateEnded(key: "0|com.food|1"))
    }
}
