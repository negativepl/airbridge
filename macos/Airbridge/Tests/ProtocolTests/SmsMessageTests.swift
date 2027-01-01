import XCTest
@testable import Protocol

final class SmsMessageTests: XCTestCase {
    private func roundTrip(_ message: Message) throws {
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(message)), message)
    }

    private func decode(_ json: String) throws -> Message {
        try JSONDecoder().decode(Message.self, from: Data(json.utf8))
    }

    func testRoundTrips() throws {
        try roundTrip(.smsConversationsRequest(page: 0, pageSize: 200, query: "kod", requestId: "r"))
        try roundTrip(.smsConversationsResponse(conversations: [], totalCount: 0, page: 0, needsPermission: true, requestId: "r"))
        try roundTrip(.smsSendRequest(address: "+48500", body: "Hi", requestId: "s"))
        try roundTrip(.smsSendResponse(success: false, error: "no_service", requestId: "s"))
        try roundTrip(.smsChanged)
    }

    func testAnswersOfAnOlderPhone() throws {
        XCTAssertEqual(try decode(#"{"type":"sms_conversations_response","conversations":[],"total_count":0,"page":0}"#),
                       .smsConversationsResponse(conversations: [], totalCount: 0, page: 0))
        XCTAssertEqual(try decode(#"{"type":"sms_send_response","success":true}"#),
                       .smsSendResponse(success: true, error: nil))
    }
}
