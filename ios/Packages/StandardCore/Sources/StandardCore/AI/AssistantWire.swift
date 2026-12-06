import Foundation

/// Wire contract with `/v1/assistant` (backend/src/assistant/routes.ts).
/// The conversation lives on the server; the device only sends user text with context,
/// or the results of tools it ran locally after checking them itself.

/// `POST /v1/assistant/conversations` → 201.
public struct AssistantConversationInfo: Codable, Hashable, Sendable {
    public var id: String
    /// Tools frozen for this conversation (the user's permissions when it started).
    public var tools: [String]
}

public struct AssistantContext: Codable, Hashable, Sendable {
    /// ISO 8601 with offset.
    public var now: String
    public var timeZone: String
    public var locale: String?

    public init(now: Date, timeZone: TimeZone, locale: Locale) {
        self.now = ISODate.format(now, timeZone: timeZone)
        self.timeZone = timeZone.identifier
        self.locale = locale.identifier
    }
}

public struct AssistantToolResult: Codable, Hashable, Sendable {
    public var toolUseId: String
    /// JSON text (or a plain message) the model reads.
    public var content: String
    public var isError: Bool?

    public init(toolUseId: String, content: String, isError: Bool? = nil) {
        self.toolUseId = toolUseId
        self.content = content
        self.isError = isError
    }

    public static func json(_ toolUseId: String, _ value: JSONValue) -> AssistantToolResult {
        AssistantToolResult(toolUseId: toolUseId, content: value.jsonString())
    }

    public static func error(_ toolUseId: String, _ message: String) -> AssistantToolResult {
        AssistantToolResult(toolUseId: toolUseId, content: JSONValue.object(["error": .string(message)]).jsonString(), isError: true)
    }
}

/// `POST /v1/assistant/conversations/:id/turns` body.
public enum AssistantTurnRequest: Encodable, Hashable, Sendable {
    case user(text: String, context: AssistantContext)
    case toolResults([AssistantToolResult])

    private enum CodingKeys: String, CodingKey { case kind, text, context, results }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .user(let text, let context):
            try container.encode("user", forKey: .kind)
            try container.encode(text, forKey: .text)
            try container.encode(context, forKey: .context)
        case .toolResults(let results):
            try container.encode("toolResults", forKey: .kind)
            try container.encode(results, forKey: .results)
        }
    }
}

public struct AssistantToolCall: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var input: [String: JSONValue]
    public var module: AIModule?
    public var access: AIAccess?
    /// Set by the server when the input does not match the tool schema; the device must
    /// answer with an error result instead of running the tool.
    public var validationError: String?
}

public struct AssistantTurnResponse: Codable, Hashable, Sendable {
    public var conversationId: String
    /// end_turn, tool_use, max_tokens, refusal, pause_turn, …
    public var stopReason: String
    public var text: String
    public var toolCalls: [AssistantToolCall]
    public var fallbackUsed: Bool
    public var model: String?
    public var truncated: Bool

    public var needsToolResults: Bool { stopReason == "tool_use" && !toolCalls.isEmpty }
}

/// `{ "error": "...", "message": "..." }` returned with non-2xx responses.
public struct BackendErrorBody: Codable, Hashable, Sendable {
    public var error: String
    public var message: String?
}
