import Foundation

public struct MailAddress: Codable, Hashable, Sendable {
    public var name: String
    public var email: String

    public init(name: String, email: String) {
        self.name = name
        self.email = email
    }

    /// The name, or the address when there is none.
    public var displayName: String { name.isEmpty ? email : name }
}

/// Header fields of one message (RFC 5322), names lowercased, values unfolded and decoded
/// (RFC 2047 encoded words).
public struct MailHeaders: Equatable, Sendable {
    public private(set) var fields: [String: [String]] = [:]

    public init(fields: [String: [String]] = [:]) { self.fields = fields }

    public init(_ data: Data) {
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        var current: (name: String, value: String)?
        func flush() {
            if let current { fields[current.name, default: []].append(MailHeaders.decodeWords(current.value.trimmingCharacters(in: .whitespaces))) }
        }
        for rawLine in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.isEmpty { continue }
            if line.first == " " || line.first == "\t" {
                current?.value += " " + line.trimmingCharacters(in: .whitespaces)
                continue
            }
            flush()
            guard let colon = line.firstIndex(of: ":") else { current = nil; continue }
            current = (line[..<colon].trimmingCharacters(in: .whitespaces).lowercased(), String(line[line.index(after: colon)...]))
        }
        flush()
    }

    public func value(_ name: String) -> String? { fields[name.lowercased()]?.first }
    public func has(_ name: String) -> Bool { !(fields[name.lowercased()]?.isEmpty ?? true) }

    public var subject: String { value("subject") ?? "" }
    public var from: MailAddress? { MailHeaders.addresses(value("from") ?? "").first }
    public var to: [MailAddress] { MailHeaders.addresses(value("to") ?? "") }
    public var cc: [MailAddress] { MailHeaders.addresses(value("cc") ?? "") }
    public var replyTo: [MailAddress] { MailHeaders.addresses(value("reply-to") ?? "") }
    public var messageID: String? {
        value("message-id").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) }.flatMap { $0.isEmpty ? nil : $0 }
    }
    /// The message IDs in References, oldest first, without angle brackets.
    public var references: [String] { MailHeaders.messageIDs(value("references") ?? "") }
    public var inReplyTo: String? { MailHeaders.messageIDs(value("in-reply-to") ?? "").first }

    /// `<a@x> <b@y>` → ["a@x", "b@y"].
    public static func messageIDs(_ text: String) -> [String] {
        var ids: [String] = []
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            let id = rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            if !id.isEmpty, !id.contains(" "), !ids.contains(id) { ids.append(id) }
            rest = rest[rest.index(after: close)...]
        }
        return ids
    }

    // MARK: Decoding

    /// `=?UTF-8?B?…?=` and `=?ISO-8859-1?Q?…?=`; whitespace between two encoded words is dropped.
    public static func decodeWords(_ text: String) -> String {
        guard text.contains("=?") else { return text }
        var result = ""
        var rest = Substring(text)
        var lastWasEncoded = false
        while let start = rest.range(of: "=?") {
            let before = rest[..<start.lowerBound]
            guard let decoded = decodeOne(rest[start.lowerBound...]) else {
                result += before + "=?"
                rest = rest[start.upperBound...]
                lastWasEncoded = false
                continue
            }
            if !(lastWasEncoded && before.allSatisfy({ $0 == " " || $0 == "\t" })) { result += before }
            result += decoded.text
            rest = decoded.rest
            lastWasEncoded = true
        }
        return result + rest
    }

    private static func decodeOne(_ text: Substring) -> (text: String, rest: Substring)? {
        // =?charset?encoding?payload?=
        let body = text.dropFirst(2)
        guard let q1 = body.firstIndex(of: "?") else { return nil }
        let charset = String(body[..<q1]).split(separator: "*").first.map(String.init) ?? ""
        let afterCharset = body[body.index(after: q1)...]
        guard let q2 = afterCharset.firstIndex(of: "?") else { return nil }
        let encoding = afterCharset[..<q2].uppercased()
        let payloadStart = afterCharset.index(after: q2)
        guard let end = afterCharset[payloadStart...].range(of: "?=") else { return nil }
        let payload = String(afterCharset[payloadStart..<end.lowerBound])
        guard !payload.contains(" ") else { return nil }
        let bytes: Data
        switch encoding {
        case "B":
            var padded = payload
            while padded.count % 4 != 0 { padded += "=" }
            guard let data = Data(base64Encoded: padded) else { return nil }
            bytes = data
        case "Q":
            bytes = quotedPrintable(payload.replacingOccurrences(of: "_", with: " "))
        default:
            return nil
        }
        return (string(bytes, charset: charset), afterCharset[end.upperBound...])
    }

    static func quotedPrintable(_ text: String) -> Data {
        var out: [UInt8] = []
        let chars = Array(text.utf8)
        var i = 0
        while i < chars.count {
            if chars[i] == UInt8(ascii: "="), i + 2 < chars.count,
               let value = UInt8(String(decoding: chars[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                out.append(value)
                i += 3
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return Data(out)
    }

    static func string(_ data: Data, charset: String) -> String {
        let encoding: String.Encoding = switch charset.lowercased() {
        case "iso-8859-1", "latin1", "iso8859-1": .isoLatin1
        case "windows-1252", "cp1252", "iso-8859-15": .windowsCP1252
        case "us-ascii", "ascii": .ascii
        case "utf-16": .utf16
        default: .utf8
        }
        return String(data: data, encoding: encoding) ?? String(decoding: data, as: UTF8.self)
    }

    /// `"Doe, Jane" <jane@example.org>, bob@example.org, Team: a@x.org;`
    public static func addresses(_ text: String) -> [MailAddress] {
        var parts: [String] = []
        var current = ""
        var inQuotes = false
        var angle = 0
        for char in text {
            switch char {
            case "\"": inQuotes.toggle(); current.append(char)
            case "<": angle += 1; current.append(char)
            case ">": angle = max(0, angle - 1); current.append(char)
            case ",", ";":
                if inQuotes || angle > 0 {
                    current.append(char)
                } else {
                    parts.append(current)
                    current = ""
                }
            default: current.append(char)
            }
        }
        parts.append(current)
        return parts.compactMap { part -> MailAddress? in
            var piece = part.trimmingCharacters(in: .whitespaces)
            // Group syntax "Team: a@x.org" keeps the address.
            if let colon = piece.firstIndex(of: ":"), !piece.contains("<"), !piece[..<colon].contains("@") {
                piece = String(piece[piece.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
            if let open = piece.lastIndex(of: "<"), let close = piece.lastIndex(of: ">"), open < close {
                let email = piece[piece.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
                var name = piece[..<open].trimmingCharacters(in: .whitespaces)
                if name.hasPrefix("\""), name.hasSuffix("\""), name.count >= 2 { name = String(name.dropFirst().dropLast()) }
                name = name.replacingOccurrences(of: "\\\"", with: "\"")
                return email.contains("@") ? MailAddress(name: name, email: email) : nil
            }
            let email = piece.split(separator: " ").first(where: { $0.contains("@") }).map(String.init) ?? ""
            return email.isEmpty ? nil : MailAddress(name: "", email: email.trimmingCharacters(in: CharacterSet(charactersIn: "()")))
        }
    }
}
