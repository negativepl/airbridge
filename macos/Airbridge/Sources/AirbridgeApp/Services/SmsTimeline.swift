import Foundation
import Protocol

/// A reply written on the Mac, from Send until the phone shows it as its own.
struct OutgoingSms: Identifiable, Equatable, Sendable {
    enum Failure: Equatable, Sendable {
        case notSent, noService, permission
        /// No answer came; the message may have left all the same.
        case unconfirmed

        /// From the phone's reason.
        init(reason: String?) {
            self = switch reason {
            case "no_service": .noService
            case "permission": .permission
            case "unconfirmed": .unconfirmed
            default: .notSent
            }
        }
    }

    enum State: Equatable, Sendable {
        case sending
        case sent(Date)
        case failed(Failure)
    }

    var id = UUID().uuidString
    let threadId: String
    let address: String
    let body: String
    var date: Date = .now
    /// The highest message id known when it was sent: the phone's own copy of
    /// it has a higher one. Ids, not times — the two clocks may differ.
    var newestKnownId: Int64
    var state: State = .sending

    /// `message` is the phone's copy of this one.
    func isCopied(as message: SmsMessageMeta) -> Bool {
        message.type != SmsMessageMeta.received && message.body == body
            && (Int64(message.id) ?? 0) > newestKnownId
    }
}

extension SmsMessageMeta {
    // Telephony.Sms.MESSAGE_TYPE_*: everything but the first was written here
    // or on the phone. 2 is sent, 4 and 6 are on their way.
    static let received = 1
    static let failed = 5
}

/// One bubble of a conversation.
struct SmsBubble: Identifiable, Equatable {
    enum Status: Equatable {
        case none, sending
        case failed(OutgoingSms.Failure)
    }

    let id: String
    let body: String
    /// Milliseconds, as the phone counts them.
    let date: Int64
    let isMine: Bool
    var status: Status = .none
    /// The reply this bubble stands for, which can be sent again.
    var outgoingId: String?

    /// A thread as it reads, oldest first: the phone's messages, then the
    /// replies it does not show yet. A reply is never shown twice: once the
    /// phone has its copy, that one is shown, except for a failed reply,
    /// which keeps the bubble it can be sent again from.
    static func timeline(messages newestFirst: [SmsMessageMeta], outgoing: [OutgoingSms]) -> [SmsBubble] {
        var claimed = Set<String>()
        var hidden = Set<String>()
        var pending: [SmsBubble] = []
        for reply in outgoing {
            // Oldest copy first: the same text sent twice is two messages.
            let copy = newestFirst.last { reply.isCopied(as: $0) && !claimed.contains($0.id) }
            if let copy { claimed.insert(copy.id) }
            let status: Status
            switch reply.state {
            case .failed(let failure):
                if let copy { hidden.insert(copy.id) }
                status = .failed(failure)
            case .sending, .sent:
                if copy != nil { continue }
                status = reply.state == .sending ? .sending : .none
            }
            pending.append(SmsBubble(id: reply.id, body: reply.body, date: Int64(reply.date.timeIntervalSince1970 * 1000),
                                     isMine: true, status: status, outgoingId: reply.id))
        }
        let shown = newestFirst.reversed().filter { !hidden.contains($0.id) }.map { message in
            SmsBubble(id: message.id, body: message.body, date: message.date,
                      isMine: message.type != SmsMessageMeta.received,
                      status: message.type == SmsMessageMeta.failed ? .failed(.notSent) : .none)
        }
        return shown + pending
    }
}
