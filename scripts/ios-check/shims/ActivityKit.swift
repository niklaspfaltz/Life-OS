// Linux stand-in for ActivityKit's `ActivityAttributes`. Type-checking only.
public protocol ActivityAttributes {
    associatedtype ContentState: Codable & Hashable
}
