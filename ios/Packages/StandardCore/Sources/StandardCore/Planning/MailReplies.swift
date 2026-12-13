import Foundation

/// Mail that waits for the user's reply, as the day planner sees it: how many messages and
/// from whom. Built on the device from the mailboxes; it is never part of what Claude reads.
public struct MailReplies: Hashable, Sendable {
    /// Messages waiting.
    public var count: Int
    /// Who wrote them, newest first, each once.
    public var senders: [String]

    public init(count: Int, senders: [String]) {
        self.count = max(count, 0)
        self.senders = senders
    }

    /// From the messages that wait (newest first, as the mail card lists them).
    public init(_ messages: [MailWaitingMessage]) {
        var seen = Set<String>()
        var senders: [String] = []
        for message in messages {
            let name = message.from.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(EventClassifier.fold(name)).inserted else { continue }
            senders.append(name)
        }
        self.init(count: messages.count, senders: senders)
    }

    public var isEmpty: Bool { count == 0 }

    /// Time to answer: 10 minutes for one message, five more for each further one, at most 30.
    public var minutes: Int { min(10 + max(count - 1, 0) * 5, 30) }

    /// "Anna is waiting for your reply", "Anna and Ben are waiting…", "Anna, Ben and 2 more are waiting…".
    public var reason: String {
        switch senders.count {
        case 0: count == 1 ? "A message is waiting for your reply" : "\(count) messages are waiting for your reply"
        case 1: "\(senders[0]) is waiting for your reply"
        case 2: "\(senders[0]) and \(senders[1]) are waiting for your reply"
        default: "\(senders[0]), \(senders[1]) and \(senders.count - 2) more are waiting for your reply"
        }
    }
}
