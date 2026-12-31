import XCTest
import Protocol
@testable import AirbridgeApp

@MainActor
final class RefreshTests: XCTestCase {
    private var connection: ConnectionService!
    private var sms: SmsService!

    override func setUp() async throws {
        connection = ConnectionService()
        sms = SmsService()
        sms.configure(connectionService: connection)
        connection.registerHandlers(clipboard: sms, fileTransfer: sms, gallery: sms, sms: sms, files: sms, notifications: sms)
        connection.upsertDevice(connectionId: "1.1.1.1:5", publicKey: "kA", name: "Phone A")
        answer(["d", "c"], of: [4, 3], page: 0, total: 4)
        answer(["b", "a"], of: [2, 1], page: 1, total: 4)
    }

    private func answer(_ ids: [String], of dates: [Int64], page: Int, total: Int) {
        let list = zip(ids, dates).map {
            SmsConversationMeta(threadId: $0, address: "+48000", displayName: $0, snippet: "", date: $1, messageCount: 1, unreadCount: 0)
        }
        sms.handleMessage(.smsConversationsResponse(conversations: list, totalCount: total, page: page))
    }

    func testCommandRRefreshesOnlyWhereThereIsSomethingToRefresh() {
        func target(_ tab: NavigationItem, open: Bool = false, deleting: Bool = false) -> NavigationItem? {
            RefreshableTab.target(tab, photoOpen: open, deleting: deleting)
        }
        XCTAssertEqual(target(.files), .files)
        XCTAssertEqual(target(.messages), .messages)
        XCTAssertEqual(target(.gallery), .gallery)
        XCTAssertNil(target(.gallery, open: true), "⌘R rotates an open photo")
        XCTAssertNil(target(.gallery, deleting: true))
        XCTAssertNil(target(.home))
        XCTAssertNil(target(.settings))
    }

    func testRefreshAsksForConversationsAndTheOpenThread() {
        sms.refresh()
        XCTAssertTrue(sms.isLoadingConversations)
        XCTAssertFalse(sms.isLoadingMessages, "no thread is open")

        sms.loadMessages(threadId: "a")
        sms.handleMessage(.smsMessagesResponse(threadId: "a", messages: [], totalCount: 0, page: 0))
        sms.refresh()
        XCTAssertTrue(sms.isLoadingMessages)
    }

    /// "a" wrote again and moved to the top; "b" is past the first page.
    func testRefreshKeepsOlderConversations() {
        answer(["a", "d"], of: [5, 4], page: 0, total: 4)
        XCTAssertEqual(sms.conversations.map(\.id), ["a", "d", "c", "b"])
    }

    func testRefreshDropsAConversationDeletedOnThePhone() {
        answer(["d", "c"], of: [4, 3], page: 0, total: 3)
        XCTAssertEqual(sms.conversations.map(\.id), ["d", "c"])
    }

    func testNextPageDoesNotRepeatAConversation() {
        answer(["b", "z"], of: [2, 0], page: 2, total: 5)
        XCTAssertEqual(sms.conversations.map(\.id), ["d", "c", "b", "a", "z"])
    }
}
