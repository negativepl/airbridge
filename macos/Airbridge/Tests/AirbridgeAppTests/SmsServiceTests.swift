import XCTest
import Protocol
@testable import AirbridgeApp

@MainActor
final class SmsServiceTests: XCTestCase {
    private var connection: ConnectionService!
    private var sms: SmsService!
    private var onScreen = true

    override func setUp() async throws {
        connection = ConnectionService()
        sms = SmsService()
        sms.configure(connectionService: connection)
        sms.isOnScreen = { [unowned self] in onScreen }
        connection.registerHandlers(clipboard: sms, fileTransfer: sms, gallery: sms, sms: sms, files: sms, notifications: sms)
        connect(5)
    }

    private func connect(_ port: Int, key: String = "kA") {
        connection.upsertDevice(connectionId: "1.1.1.1:\(port)", publicKey: key, name: key)
    }

    private func convo(_ id: String, date: Int64 = 1, name: String? = nil) -> SmsConversationMeta {
        SmsConversationMeta(threadId: id, address: "+48000", displayName: name ?? id, snippet: "", date: date, messageCount: 1, unreadCount: 0)
    }

    private func message(_ id: String, _ body: String = "x", type: Int = 1) -> SmsMessageMeta {
        SmsMessageMeta(id: id, address: "+48000", body: body, date: Int64(id)!, type: type, read: true)
    }

    private func answerList(_ ids: [String], total: Int? = nil, denied: Bool = false, request: String? = nil) {
        sms.handleMessage(.smsConversationsResponse(conversations: ids.map { convo($0) }, totalCount: total ?? ids.count,
                                                    page: 0, needsPermission: denied, requestId: request))
    }

    private func answerThread(_ id: String, _ messages: [SmsMessageMeta], total: Int? = nil) {
        sms.handleMessage(.smsMessagesResponse(threadId: id, messages: messages, totalCount: total ?? messages.count, page: 0))
    }

    private func openThread(_ id: String, _ messages: [SmsMessageMeta]) {
        sms.loadIfNeeded()
        answerList([id])
        sms.open(sms.conversations.first { $0.id == id })
        answerThread(id, messages)
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<100 where !condition() { try? await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }

    // MARK: Only while it can be seen

    func testNothingIsAskedForWhileMessagesCannotBeSeen() {
        onScreen = false
        sms.loadIfNeeded()
        sms.handleMessage(.smsChanged)
        connection.disconnect()
        connect(6)
        sms.loadIfNeeded()
        XCTAssertFalse(sms.isLoadingConversations)

        onScreen = true
        sms.loadIfNeeded()
        XCTAssertTrue(sms.isLoadingConversations, "seen again, it catches up")
    }

    func testAFreshListIsNotAskedForAgain() {
        sms.loadIfNeeded()
        answerList(["a"])
        sms.loadIfNeeded()
        XCTAssertFalse(sms.isLoadingConversations)
    }

    // MARK: New messages

    func testANewMessageRefreshesTheListAndTheOpenThreadWithoutASpinner() {
        openThread("t1", [message("1")])
        sms.handleMessage(.smsChanged)
        XCTAssertTrue(sms.isLoadingConversations)
        XCTAssertTrue(sms.isLoadingMessages)
        XCTAssertFalse(sms.isWaiting)
        answerThread("t1", [message("2"), message("1")])
        XCTAssertEqual(sms.timeline.map(\.id), ["1", "2"])
    }

    func testAChangeDuringALoadIsFollowedByAnotherLoad() {
        sms.loadIfNeeded()
        sms.handleMessage(.smsChanged)
        answerList(["a"])
        XCTAssertTrue(sms.isLoadingConversations, "the answer may predate the change")
        answerList(["b", "a"])
        XCTAssertFalse(sms.isLoadingConversations)
    }

    func testAListThatFailedIsNotAskedForInALoop() async {
        sms.requestTimeout = 0.1
        sms.loadIfNeeded()
        let failed = await waitUntil { sms.conversationsLoadFailed }
        XCTAssertTrue(failed)
        XCTAssertFalse(sms.isLoadingConversations)
    }

    func testTheEndOfTheListReachedDuringARefreshLoadsTheNextPageAfterIt() {
        sms.loadIfNeeded()
        answerList((1...30).map(String.init), total: 40)
        sms.handleMessage(.smsChanged)
        sms.loadMoreConversations()
        answerList((1...30).map(String.init), total: 40)
        XCTAssertTrue(sms.isLoadingConversations, "the next page was asked for")
    }

    // MARK: Connection

    func testAShortDisconnectKeepsTheConversationAndTheDraft() {
        openThread("t1", [message("1")])
        sms.setDraft("On my w", for: "t1")
        connection.disconnect()
        XCTAssertNil(sms.openConversation)
        XCTAssertTrue(sms.timeline.isEmpty, "messages themselves are not kept")

        connect(6)
        sms.loadIfNeeded()
        XCTAssertEqual(sms.openConversation?.id, "t1")
        XCTAssertEqual(sms.draft(for: "t1"), "On my w")
        XCTAssertTrue(sms.isLoadingMessages)
        answerThread("t1", [message("1")])
        XCTAssertEqual(sms.timeline.count, 1)
    }

    func testAnotherPhoneDoesNotGetTheDraft() {
        openThread("t1", [message("1")])
        sms.setDraft("private", for: "t1")
        connection.disconnect()
        connect(7, key: "kB")
        XCTAssertNil(sms.openConversation)
        XCTAssertEqual(sms.draft(for: "t1"), "")
    }

    func testEachConversationHasItsOwnDraft() {
        sms.setDraft("one", for: "t1")
        sms.setDraft("two", for: "t2")
        XCTAssertEqual(sms.draft(for: "t1"), "one")
        XCTAssertEqual(sms.draft(for: "t2"), "two")
    }

    // MARK: Replies

    private func send(_ text: String) -> String {
        sms.sendMessage(to: sms.openConversation!, body: text)
        return sms.outgoing.last!.id
    }

    func testAReplyThatDidNotGoOutStaysAndCanBeSentAgain() {
        openThread("t1", [message("1")])
        let id = send("Hi")
        XCTAssertEqual(sms.timeline.last?.status, .sending)
        sms.handleMessage(.smsSendResponse(success: false, error: "no_service", requestId: id))
        XCTAssertEqual(sms.timeline.last?.status, .failed(.noService))
        XCTAssertEqual(sms.timeline.last?.body, "Hi")

        sms.resend(id)
        XCTAssertEqual(sms.timeline.last?.status, .sending)
        sms.handleMessage(.smsSendResponse(success: false, error: nil, requestId: id))
        XCTAssertEqual(sms.timeline.last?.status, .sending, "a late answer to the first attempt")

        sms.discard(sms.outgoing[0].id)
        XCTAssertEqual(sms.timeline.map(\.id), ["1"])
    }

    func testASentReplyIsShownOnceWhenThePhoneHasItsCopy() {
        openThread("t1", [message("1", "Hi", type: 2)])
        let id = send("Hi")
        XCTAssertEqual(sms.timeline.count, 2, "the older, same text is another message")

        sms.handleMessage(.smsChanged)
        answerThread("t1", [message("2", "Hi", type: 4), message("1", "Hi", type: 2)])
        XCTAssertEqual(sms.timeline.map(\.id), ["1", "2"])

        sms.handleMessage(.smsSendResponse(success: true, error: nil, requestId: id))
        XCTAssertEqual(sms.timeline.map(\.id), ["1", "2"])
        answerThread("t1", [message("2", "Hi", type: 2), message("1", "Hi", type: 2)])
        XCTAssertTrue(sms.outgoing.isEmpty)
        XCTAssertEqual(sms.timeline.map(\.id), ["1", "2"])
    }

    func testTheSameTextSentTwiceIsTwoMessages() {
        openThread("t1", [message("1")])
        _ = send("Ok")
        _ = send("Ok")
        sms.handleMessage(.smsChanged)
        answerThread("t1", [message("2", "Ok", type: 2), message("1")])
        XCTAssertEqual(sms.timeline.map(\.body), ["x", "Ok", "Ok"])
    }

    func testAFailedReplyIsNotShownTwiceWithThePhonesFailedCopy() {
        openThread("t1", [message("1")])
        let id = send("Hi")
        sms.handleMessage(.smsSendResponse(success: false, error: "failed", requestId: id))
        answerThread("t1", [message("2", "Hi", type: 5), message("1")])
        XCTAssertEqual(sms.timeline.count, 2)
        XCTAssertEqual(sms.timeline.last?.outgoingId, id, "the one that can be sent again")
    }

    func testAMessageThatFailedOnThePhoneIsMineAndSaysSo() {
        openThread("t1", [message("1", "Hi", type: 5)])
        XCTAssertEqual(sms.timeline.first?.isMine, true)
        XCTAssertEqual(sms.timeline.first?.status, .failed(.notSent))
    }

    func testNoAnswerToAReplyIsNotReportedAsSent() {
        openThread("t1", [message("1")])
        let id = send("Hi")
        connection.disconnect()
        connect(6)
        XCTAssertEqual(sms.outgoing.first?.state, .failed(.unconfirmed))
        sms.handleMessage(.smsSendResponse(success: true, error: nil, requestId: id))
        guard case .sent = sms.outgoing.first?.state else { return XCTFail("the late answer counts") }
    }

    func testAPhoneThatDoesNotNameTheReplyMeansTheFirstWaiting() {
        openThread("t1", [message("1")])
        _ = send("one")
        _ = send("two")
        sms.handleMessage(.smsSendResponse(success: false, error: "x"))
        XCTAssertEqual(sms.outgoing.map(\.state), [.failed(.notSent), .sending])
    }

    // MARK: Search

    func testOnlyTheAnswerToTheLastSearchCounts() async {
        sms.searchDelay = 0
        sms.loadIfNeeded()
        answerList(["a", "b"])
        sms.search("kod")
        XCTAssertTrue(sms.isSearching)
        answerList(["old"], request: "another")
        XCTAssertNil(sms.searchResults)
        XCTAssertEqual(sms.conversations.map(\.id), ["a", "b"], "a search never replaces the list")

        let asked = await waitUntil { sms.searchRequest != nil }
        XCTAssertTrue(asked)
        answerList(["z"], request: sms.searchRequest)
        XCTAssertEqual(sms.searchResults?.map(\.id), ["z"])
        XCTAssertFalse(sms.isSearching)

        sms.open(sms.searchResults?.first)
        sms.search("")
        XCTAssertNil(sms.searchResults)
        XCTAssertEqual(sms.openConversation?.id, "z", "open, though the list has no such row yet")
    }

    func testAPhoneThatCannotSearchLeavesTheMacsOwnSearch() async {
        sms.searchDelay = 0
        sms.requestTimeout = 0.1
        sms.search("kod")
        let ended = await waitUntil { !sms.isSearching }
        XCTAssertTrue(ended)
        XCTAssertNil(sms.searchResults)
    }

    // MARK: Permission

    func testAMissingPermissionIsToldApartFromSilence() {
        sms.loadIfNeeded()
        answerList([], denied: true)
        XCTAssertTrue(sms.needsPermission)
        XCTAssertFalse(sms.conversationsLoadFailed)
        sms.refresh()
        answerList(["a"])
        XCTAssertFalse(sms.needsPermission)
    }
}
