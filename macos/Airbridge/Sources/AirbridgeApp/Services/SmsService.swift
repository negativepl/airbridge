import Foundation
import AppKit
import Protocol

@Observable
@MainActor
final class SmsService: MessageHandler, ActiveDeviceObserver {

    private(set) var conversations: [SmsConversationMeta] = []
    /// The conversation on screen. Kept apart from the list: one a search
    /// found may be far past the pages loaded so far.
    private(set) var openConversation: SmsConversationMeta?
    private(set) var currentMessages: [SmsMessageMeta] = []
    private(set) var currentThreadId: String?
    private(set) var totalConversations: Int = 0
    private(set) var totalMessages: Int = 0
    private(set) var isLoadingConversations: Bool = false
    /// The phone has answered a conversations request for this device. Tells
    /// "the phone has no messages to show" from "nothing was asked yet".
    private(set) var conversationsLoaded: Bool = false
    private(set) var isLoadingMessages: Bool = false
    /// The open thread's newest page is in, even if it holds nothing.
    private(set) var messagesLoaded: Bool = false
    /// The last conversations request received no response within `requestTimeout`.
    /// Views show a retryable failure state instead of spinning forever.
    private(set) var conversationsLoadFailed: Bool = false
    /// Same as `conversationsLoadFailed`, for the messages-of-a-thread request.
    private(set) var messagesLoadFailed: Bool = false
    /// The phone has not let AirBridge read SMS.
    private(set) var needsPermission: Bool = false
    /// Replies written here that the phone does not show yet, oldest first.
    private(set) var outgoing: [OutgoingSms] = []
    /// Replies begun and not sent, by thread.
    private var drafts: [String: String] = [:]
    /// The conversations the phone found for the current search; nil until it
    /// answers, and with a phone that cannot search.
    private(set) var searchResults: [SmsConversationMeta]?
    private(set) var isSearching: Bool = false

    private let pageSize = 30
    private static let searchPageSize = 200
    private weak var connectionService: ConnectionService?
    /// How long a listing request may wait for the phone's response before it
    /// counts as lost (frozen phone app, reply dropped on a live socket).
    /// Internal so tests can shorten it.
    @ObservationIgnored var requestTimeout: TimeInterval = 20
    /// The phone itself waits up to 45 s for the network to take a message.
    @ObservationIgnored var sendTimeout: TimeInterval = 60
    @ObservationIgnored var searchDelay: TimeInterval = 0.3
    /// Messages is the tab shown, in a window that can be seen. Asked at the
    /// moment of use, so a closed window never counts.
    @ObservationIgnored var isOnScreen: () -> Bool = { false }

    @ObservationIgnored private var conversationsWatchdogTask: Task<Void, Never>?
    @ObservationIgnored private var messagesWatchdogTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// When the pending requests left, for the response time in the diagnostics log.
    @ObservationIgnored private var conversationsRequestedAt: Date?
    @ObservationIgnored private var messagesRequestedAt: Date?
    /// What is shown may be out of date; the next `loadIfNeeded` asks again.
    @ObservationIgnored private var listStale = true
    @ObservationIgnored private var threadStale = false
    @ObservationIgnored private var searchStale = false
    /// The end of the list was reached while another page was on its way.
    @ObservationIgnored private var wantsMoreConversations = false
    @ObservationIgnored private var searchQuery = ""
    /// The search waiting for its answer. Readable so tests can give one.
    @ObservationIgnored private(set) var searchRequest: String?
    /// The loads in flight were not asked for by the user; no spinner for them.
    private var quietList = false
    private var quietThread = false

    /// Where a phone was left. Only which conversation was open and the
    /// user's own words: messages themselves are asked for again.
    private struct Place {
        let open: SmsConversationMeta?
        let drafts: [String: String]
        let outgoing: [OutgoingSms]
    }
    @ObservationIgnored private var places: [String: Place] = [:]
    /// The phone whose messages are shown.
    @ObservationIgnored private var shownDevice: String?

    func configure(connectionService: ConnectionService) {
        self.connectionService = connectionService
        // Earlier versions wrote conversation lists and whole threads to disk.
        DeviceDataCache.shared.removeFiles(named: "sms-")
    }

    // SMS stay on the phone: nothing of them is kept on the Mac beyond the
    // conversation on screen. Each opening asks the phone again.

    /// The user is waiting for the phone.
    var isWaiting: Bool {
        (isLoadingConversations && !quietList) || (isLoadingMessages && !quietThread) || isSearching
    }

    // MARK: - Loading

    /// Asks for whatever is missing or out of date, while it can be seen.
    func loadIfNeeded() {
        guard isOnScreen() else { return }
        // Phones before `smsChanged` say nothing of a new message, and the
        // permission is given on the phone.
        let age = conversationsRequestedAt.map { Date.now.timeIntervalSince($0) } ?? .infinity
        if age > Self.freshFor || (needsPermission && age > 1) {
            listStale = true
            threadStale = currentThreadId != nil
        }
        loadStale()
    }

    private static let freshFor: TimeInterval = 60

    private func loadStale() {
        guard connectionService?.isConnected == true else { return }
        if listStale, !isLoadingConversations {
            quietList = conversationsLoaded
            requestConversations(page: 0)
        }
        if threadStale, !isLoadingMessages, let currentThreadId {
            quietThread = messagesLoaded
            requestMessages(threadId: currentThreadId, page: 0)
        }
        if searchStale { sendSearch() }
    }

    func loadConversations(page: Int = 0) {
        quietList = false
        requestConversations(page: page)
    }

    private func requestConversations(page: Int) {
        guard let connectionService, connectionService.isConnected, !isLoadingConversations else { return }
        isLoadingConversations = true
        conversationsLoadFailed = false
        conversationsRequestedAt = .now
        if page == 0 { listStale = false }
        Task {
            try? await connectionService.sendToActive(Message.smsConversationsRequest(page: page, pageSize: pageSize))
        }
        conversationsWatchdogTask?.cancel()
        conversationsWatchdogTask = startWatchdog { service in
            guard service.isLoadingConversations else { return }
            service.isLoadingConversations = false
            service.conversationsLoadFailed = true
            service.listStale = true
            service.wantsMoreConversations = false
        }
    }

    /// The newest conversations, and the open thread's newest messages. What
    /// is already on its way is followed by another request.
    func refresh() {
        markStale()
        loadStale()
        quietList = false
        quietThread = false
    }

    private func markStale() {
        listStale = true
        threadStale = currentThreadId != nil
        searchStale = !searchQuery.isEmpty
    }

    /// The next page of conversations, when the phone has more.
    func loadMoreConversations() {
        guard conversations.count < totalConversations else { return }
        guard !isLoadingConversations else { wantsMoreConversations = true; return }
        loadConversations(page: conversations.count / pageSize)
    }

    /// Opens a conversation from the list, or none.
    func open(_ conversation: SmsConversationMeta?) {
        guard conversation?.id != openConversation?.id else { return }
        openConversation = conversation
        if let conversation {
            loadMessages(threadId: conversation.threadId)
        } else {
            closeThread()
        }
    }

    private func closeThread() {
        messagesWatchdogTask?.cancel()
        isLoadingMessages = false
        messagesLoadFailed = false
        messagesLoaded = false
        threadStale = false
        currentMessages = []
        currentThreadId = nil
        totalMessages = 0
    }

    /// The open thread has older messages the phone has not sent yet.
    var hasOlderMessages: Bool { currentThreadId != nil && currentMessages.count < totalMessages }

    /// The next page back in the open thread, when it has one.
    func loadOlderMessages() {
        guard let currentThreadId, hasOlderMessages else { return }
        loadMessages(threadId: currentThreadId, page: currentMessages.count / pageSize)
    }

    func loadMessages(threadId: String, page: Int = 0) {
        quietThread = false
        requestMessages(threadId: threadId, page: page)
    }

    private func requestMessages(threadId: String, page: Int) {
        // Only a request for the thread already loading waits; another thread
        // replaces it. Rejected, a conversation picked mid-load never loaded:
        // the earlier thread's reply was dropped and the panel stayed empty.
        guard let connectionService, connectionService.isConnected,
              !(isLoadingMessages && currentThreadId == threadId) else { return }
        isLoadingMessages = true
        messagesLoadFailed = false
        // Another thread starts empty. The open one refreshing (after a reply
        // is sent) keeps what is on screen; its newest page merges in.
        if currentThreadId != threadId {
            currentMessages = []
            totalMessages = 0
            messagesLoaded = false
            currentThreadId = threadId
        }
        messagesRequestedAt = .now
        if page == 0 { threadStale = false }
        Task {
            try? await connectionService.sendToActive(Message.smsMessagesRequest(threadId: threadId, page: page, pageSize: pageSize))
        }
        messagesWatchdogTask?.cancel()
        messagesWatchdogTask = startWatchdog { service in
            guard service.isLoadingMessages else { return }
            service.isLoadingMessages = false
            service.messagesLoadFailed = true
            service.threadStale = true
        }
    }

    /// Fails an in-flight listing request when no response arrives within
    /// `requestTimeout` — the WebSocket itself still looks healthy in that
    /// case, so without this the view would spin forever.
    private func startWatchdog(onTimeout: @escaping @MainActor (SmsService) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: UInt64(self.requestTimeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            onTimeout(self)
        }
    }

    private static func elapsedMillis(since start: Date?) -> Int {
        start.map { Int(Date.now.timeIntervalSince($0) * 1000) } ?? -1
    }

    // MARK: - Search

    /// Looks for `text` in every message on the phone once typing pauses.
    /// The results of the search before stay until the new ones are in.
    func search(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard query != searchQuery else { return }
        searchQuery = query
        searchTask?.cancel()
        searchRequest = nil
        searchStale = false
        guard !query.isEmpty else {
            searchResults = nil
            isSearching = false
            return
        }
        isSearching = connectionService?.isConnected == true
        searchTask = Task { [weak self, searchDelay] in
            try? await Task.sleep(for: .seconds(searchDelay))
            guard !Task.isCancelled else { return }
            self?.sendSearch()
        }
    }

    private func sendSearch() {
        guard let connectionService, connectionService.isConnected, !searchQuery.isEmpty else { return }
        searchStale = false
        let request = UUID().uuidString
        let query = searchQuery
        searchRequest = request
        searchTask?.cancel()
        searchTask = Task { [weak self, requestTimeout] in
            try? await connectionService.sendToActive(Message.smsConversationsRequest(
                page: 0, pageSize: Self.searchPageSize, query: query, requestId: request))
            // No answer to this search: a phone that cannot search. The
            // conversations already here are searched on the Mac then.
            try? await Task.sleep(for: .seconds(requestTimeout))
            guard !Task.isCancelled, let self, self.searchRequest == request else { return }
            self.searchRequest = nil
            self.isSearching = false
        }
    }

    // MARK: - Replies

    func draft(for threadId: String) -> String { drafts[threadId] ?? "" }

    func setDraft(_ text: String, for threadId: String) {
        drafts[threadId] = text.isEmpty ? nil : text
    }

    /// The open conversation as it reads, replies on their way included.
    var timeline: [SmsBubble] {
        SmsBubble.timeline(messages: currentMessages, outgoing: outgoing.filter { $0.threadId == currentThreadId })
    }

    func sendMessage(to conversation: SmsConversationMeta, body: String) {
        let reply = OutgoingSms(threadId: conversation.threadId, address: conversation.address, body: body,
                                newestKnownId: newestKnownId)
        outgoing.append(reply)
        deliver(reply)
    }

    /// Sends a reply that did not go out once more.
    func resend(_ id: String) {
        guard let index = outgoing.firstIndex(where: { $0.id == id }) else { return }
        // A late answer to the first attempt must not settle this one.
        outgoing[index].id = UUID().uuidString
        outgoing[index].state = .sending
        outgoing[index].date = .now
        outgoing[index].newestKnownId = newestKnownId
        deliver(outgoing[index])
    }

    func discard(_ id: String) {
        outgoing.removeAll { $0.id == id }
    }

    private var newestKnownId: Int64 { currentMessages.compactMap { Int64($0.id) }.max() ?? 0 }

    private func deliver(_ reply: OutgoingSms) {
        guard let connectionService, connectionService.isConnected else {
            settle(reply.id, as: .failed(.notSent))
            return
        }
        Task { [weak self, sendTimeout] in
            do {
                try await connectionService.sendToActive(Message.smsSendRequest(
                    address: reply.address, body: reply.body, requestId: reply.id))
            } catch {
                self?.settle(reply.id, as: .failed(.notSent))
                return
            }
            try? await Task.sleep(for: .seconds(sendTimeout))
            guard let self, self.outgoing.first(where: { $0.id == reply.id })?.state == .sending else { return }
            self.settle(reply.id, as: .failed(.unconfirmed))
        }
    }

    private func settle(_ id: String, as state: OutgoingSms.State) {
        guard let index = outgoing.firstIndex(where: { $0.id == id }) else { return }
        outgoing[index].state = state
    }

    // MARK: - Device and messages

    /// The device our requests target changed (switch, drop, or disconnect):
    /// any in-flight load belongs to the previous phone — drop its
    /// loading/failure state so the stale `isLoading*` guards cannot reject
    /// the reload for the new device (the "empty list forever" bug).
    func activeDeviceChanged() {
        // A phone can drop off for a moment: back, it is shown where it was
        // left. An answer to a reply on its way may be lost with it.
        if let shownDevice {
            places[shownDevice] = Place(open: openConversation, drafts: drafts, outgoing: outgoing.map {
                var reply = $0
                if reply.state == .sending { reply.state = .failed(.unconfirmed) }
                return reply
            })
        }
        conversationsWatchdogTask?.cancel()
        searchTask?.cancel()
        isLoadingConversations = false
        conversationsLoaded = false
        conversationsLoadFailed = false
        needsPermission = false
        wantsMoreConversations = false
        // Conversations and messages belong to the previous phone — clear
        // them so they are never shown as the new device's data.
        conversations = []
        totalConversations = 0
        closeThread()
        searchResults = nil
        searchRequest = nil
        isSearching = false

        shownDevice = connectionService?.activeDevice?.publicKey
        let place = shownDevice.flatMap { places[$0] }
        openConversation = place?.open
        currentThreadId = place?.open?.threadId
        drafts = place?.drafts ?? [:]
        outgoing = place?.outgoing ?? []
        markStale()
    }

    func handleMessage(_ message: Message) {
        switch message {
        case .smsConversationsResponse(let found, let total, _, _, let request?):
            // Only the last search counts; typing on has made others moot.
            guard request == searchRequest else { return }
            searchTask?.cancel()
            searchRequest = nil
            isSearching = false
            searchResults = found
            Diag.log("SMS", "search: \(found.count) of \(total)")

        case .smsConversationsResponse(let convos, let total, let page, let denied, nil):
            conversationsWatchdogTask?.cancel()
            conversationsLoadFailed = false
            needsPermission = denied
            if page == 0 {
                // As with messages below: older pages already loaded stay, or
                // a refresh would close a conversation picked from one of them.
                // More than the phone has means one was deleted there.
                let fresh = Set(convos.map(\.id))
                let oldestFresh = convos.last?.date ?? .max
                let merged = convos + conversations.filter { !fresh.contains($0.id) && $0.date <= oldestFresh }
                conversations = merged.count > total ? convos : merged
            } else {
                let known = Set(conversations.map(\.id))
                conversations.append(contentsOf: convos.filter { !known.contains($0.id) })
            }
            if let open = convos.first(where: { $0.id == openConversation?.id }) { openConversation = open }
            totalConversations = total
            isLoadingConversations = false
            conversationsLoaded = true
            Diag.log("SMS", "conversations page \(page): \(convos.count) in \(Self.elapsedMillis(since: conversationsRequestedAt)) ms")
            if wantsMoreConversations {
                wantsMoreConversations = false
                loadMoreConversations()
            }
            followUp()

        case .smsMessagesResponse(let threadId, let msgs, let total, let page):
            guard threadId == currentThreadId else { return }
            messagesWatchdogTask?.cancel()
            messagesLoadFailed = false
            if page == 0 {
                // The fresh newest page replaces only its own span; older
                // pages already scrolled through stay where the reader is.
                let fresh = Set(msgs.map(\.id))
                let oldestFresh = msgs.last?.date ?? .max
                currentMessages = msgs + currentMessages.filter { !fresh.contains($0.id) && $0.date <= oldestFresh }
                messagesLoaded = true
                // Asked for after they were sent, this page has them.
                outgoing.removeAll {
                    guard case .sent(let at) = $0.state, $0.threadId == threadId else { return false }
                    return (messagesRequestedAt ?? .distantPast) >= at
                }
            } else {
                // A message arriving between pages shifts the phone's offsets
                // by one; skip what is already here rather than show it twice.
                let known = Set(currentMessages.map(\.id))
                currentMessages.append(contentsOf: msgs.filter { !known.contains($0.id) })
            }
            totalMessages = total
            isLoadingMessages = false
            Diag.log("SMS", "thread \(threadId) page \(page): \(msgs.count) of \(total) in \(Self.elapsedMillis(since: messagesRequestedAt)) ms")
            followUp()

        case .smsSendResponse(let success, let error, let request):
            // Older phones do not say which reply they mean: the first waiting.
            guard let id = request ?? outgoing.first(where: { $0.state == .sending })?.id else { return }
            settle(id, as: success ? .sent(.now) : .failed(.init(reason: error)))
            Diag.log("SMS", success ? "sent" : "not sent: \(error ?? "?")")
            markStale()
            loadIfNeeded()

        case .smsChanged:
            markStale()
            loadIfNeeded()

        default:
            break
        }
    }

    /// Something changed while the last request was on its way.
    private func followUp() {
        if listStale || threadStale { loadIfNeeded() }
    }
}
