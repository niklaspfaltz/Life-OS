import Foundation

public struct ValidationError: Error, Equatable, Sendable {
    public var path: String
    public var message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = path.isEmpty ? message : "\(path): \(message)"
    }
}

/// Validates tool arguments against the JSON Schema subset used by the tool catalog:
/// `type` (object, array, string, integer, number, boolean), `properties`, `required`,
/// `additionalProperties: false`, `enum`, `minimum`, `maximum`, `minLength`, `maxLength`,
/// `minItems`, `maxItems`, `pattern`, `items`.
public enum ToolArgumentValidator {
    public static func validate(arguments: JSONValue, schema: JSONValue) -> Result<Void, ValidationError> {
        do {
            try check(arguments, against: schema, path: "")
            return .success(())
        } catch let error as ValidationError {
            return .failure(error)
        } catch {
            return .failure(ValidationError(path: "", message: "\(error)"))
        }
    }

    private static func check(_ value: JSONValue, against schema: JSONValue, path: String) throws {
        if let allowed = schema["enum"]?.arrayValue, !allowed.contains(value) {
            throw ValidationError(path: path, message: "must be one of \(allowed.compactMap(\.stringValue).joined(separator: ", "))")
        }
        guard let type = schema["type"]?.stringValue else { return }

        switch type {
        case "object":
            guard let object = value.objectValue else { throw ValidationError(path: path, message: "must be an object") }
            let properties = schema["properties"]?.objectValue ?? [:]
            for required in schema["required"]?.arrayValue?.compactMap(\.stringValue) ?? [] where object[required] == nil || object[required]?.isNull == true {
                throw ValidationError(path: join(path, required), message: "is required")
            }
            if schema["additionalProperties"]?.boolValue == false {
                for key in object.keys.sorted() where properties[key] == nil {
                    throw ValidationError(path: join(path, key), message: "is not allowed")
                }
            }
            for (key, child) in object.sorted(by: { $0.key < $1.key }) {
                if child.isNull { continue } // optional fields may be explicitly null
                if let childSchema = properties[key] { try check(child, against: childSchema, path: join(path, key)) }
            }

        case "array":
            guard let array = value.arrayValue else { throw ValidationError(path: path, message: "must be an array") }
            if let min = schema["minItems"]?.intValue, array.count < min { throw ValidationError(path: path, message: "needs at least \(min) items") }
            if let max = schema["maxItems"]?.intValue, array.count > max { throw ValidationError(path: path, message: "allows at most \(max) items") }
            if let itemSchema = schema["items"] {
                for (index, item) in array.enumerated() { try check(item, against: itemSchema, path: "\(path)[\(index)]") }
            }

        case "string":
            guard let string = value.stringValue else { throw ValidationError(path: path, message: "must be a string") }
            if let min = schema["minLength"]?.intValue, string.count < min { throw ValidationError(path: path, message: "must have at least \(min) characters") }
            if let max = schema["maxLength"]?.intValue, string.count > max { throw ValidationError(path: path, message: "must have at most \(max) characters") }
            if let pattern = schema["pattern"]?.stringValue {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
                let range = NSRange(string.startIndex..<string.endIndex, in: string)
                if regex.firstMatch(in: string, range: range) == nil {
                    throw ValidationError(path: path, message: "has an invalid format")
                }
            }

        case "integer", "number":
            guard let number = value.doubleValue else { throw ValidationError(path: path, message: "must be a number") }
            if type == "integer" && number.rounded() != number { throw ValidationError(path: path, message: "must be an integer") }
            if let min = schema["minimum"]?.doubleValue, number < min { throw ValidationError(path: path, message: "must be ≥ \(format(min))") }
            if let max = schema["maximum"]?.doubleValue, number > max { throw ValidationError(path: path, message: "must be ≤ \(format(max))") }

        case "boolean":
            guard value.boolValue != nil else { throw ValidationError(path: path, message: "must be true or false") }

        default:
            return
        }
    }

    private static func join(_ path: String, _ key: String) -> String { path.isEmpty ? key : "\(path).\(key)" }

    private static func format(_ number: Double) -> String {
        number.rounded() == number ? String(Int(number)) : String(number)
    }
}
