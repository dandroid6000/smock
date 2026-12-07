//
//  ArgumentMatcher.swift
//  Smock
//
//  Created by Dan Kane on 6/16/26.
//

#if DEBUG
#if swift(>=6.0)
import Synchronization
#else
// Fallback to swift-mutex implementation
import Mutex
#endif

/// The matcher must be invoked before accessing the `actual` value.
struct MatcherNotInvoked: Error {}

/// A typed matcher that can be used to stub or verify mock behavior.
///
/// The matcher can be initialized by most literal types, or using the `.any` or `.equalTo(_:)` factories.
public final class ArgumentMatcher<T: Sendable>: AnyArgumentMatcher, @unchecked Sendable {
    /// Matches any argument.
    ///
    /// - parameter type: The argument type. Defaults to `T.self`, but can be passed explicitly to disambiguate
    ///                   methods with overloaded argument types.
    public static func any(_ type: T.Type = T.self) -> ArgumentMatcher<T> { .init(mode: .any) }

    /// Matches arguments equal to the provided value.
    ///
    /// - Note: Values conforming to `Equatable` will be evaluated as such. Non-Equatable reference types will be evaluated
    /// as matching if and only if they refer to the same object (`===` semantics). Non-Equatable value types will never match.
    public static func equalTo(_ value: T) -> ArgumentMatcher<T> { .init(mode: .equalTo(value)) }

    internal enum Mode {
        case any
        case equalTo(T)
    }

    /// The actual value passed to `matches(_:)`.
    /// - throws: `MatcherNotInvoked` if accessed before `matches(_:)` is invoked.
    public var actual: T {
        get throws(MatcherNotInvoked) {
            switch _actual.withLock({ $0 }) {
            case .none: throw MatcherNotInvoked()
            case .some(let value): return value
            }
        }
    }

    internal let mode: Mode

    private let _actual = Mutex<T?>(.none)

    fileprivate init(mode: Mode) {
        self.mode = mode
    }

    func matches(_ other: Any?) -> Bool {
        // Ensure types match
        guard let typed = other as? T else { return false }

        // Capture the actual value
        _actual.withLock { $0 = typed }

        switch mode {
        case .any:
            return other is T
        case .equalTo(let equatable as any Equatable):
            return Self.isEqual(equatable, typed)
        case .equalTo(let value):
            // Fallback to reference identity
            // - Note: cast succeeds for value types, but will return false
            let valueRef = value as AnyObject
            let otherRef = other as AnyObject
            return valueRef === otherRef
        }
    }

    /// Generic method to cast and compare Equatable types
    private static func isEqual<E: Equatable>(_ lhs: E, _ rhs: T) -> Bool {
        guard let rhsTyped = rhs as? E else { return false }
        return lhs == rhsTyped
    }
}

extension ArgumentMatcher: CustomStringConvertible {
    public var description: String {
        switch mode {
        case .any: ".any"
        case .equalTo(let value): "\(value)"
        }
    }
}

// MARK: Literal conformance

// e.g., `true` is interpreted as `.equalTo(true)`
extension ArgumentMatcher: ExpressibleByBooleanLiteral where T == BooleanLiteralType {
    public convenience init(booleanLiteral value: BooleanLiteralType) {
        self.init(mode: .equalTo(value))
    }
}

// e.g., `2` is interpreted as `.equalTo(2)`
extension ArgumentMatcher: ExpressibleByIntegerLiteral where T == IntegerLiteralType {
    public convenience init(integerLiteral value: IntegerLiteralType) {
        self.init(mode: .equalTo(value))
    }
}

// e.g., `1.5` is interpreted as `.equalTo(1.5)`
// Note: Using T: BinaryFloatingPoint to cover both Float and Double
extension ArgumentMatcher: ExpressibleByFloatLiteral where T: BinaryFloatingPoint {
    public convenience init(floatLiteral value: FloatLiteralType) {
        // Invoke T.init to cast to the correct type
        self.init(mode: .equalTo(T(value)))
    }
}

// e.g., `"foo"` is interpreted as `.equalTo("foo")`
extension ArgumentMatcher: ExpressibleByStringLiteral, ExpressibleByExtendedGraphemeClusterLiteral, ExpressibleByUnicodeScalarLiteral where T == StringLiteralType {
    public convenience init(stringLiteral value: StringLiteralType) {
        self.init(mode: .equalTo(value))
    }

    public convenience init(extendedGraphemeClusterLiteral value: StringLiteralType) {
        self.init(mode: .equalTo(value))
    }

    public convenience init(unicodeScalarLiteral value: StringLiteralType) {
        self.init(mode: .equalTo(value))
    }
}

// e.g., `[1,2,3]` is interpreted as `.equalTo([1,2,3])`
extension ArgumentMatcher: ExpressibleByArrayLiteral where T: ExpressibleByArrayLiteral {
    public convenience init(arrayLiteral elements: T.ArrayLiteralElement...) {
        if let array = elements as? T {
            self.init(mode: .equalTo(array))
        } else {
            fatalError("Unsupported array literal for \(T.self)")
        }
    }
}

// e.g., `{"id":123}` is interpreted as `.equalTo({"id":123})`
extension ArgumentMatcher: ExpressibleByDictionaryLiteral where T: ExpressibleByDictionaryLiteral, T.Key: Hashable {
    public convenience init(dictionaryLiteral elements: (T.Key, T.Value)...) {
        if let dictionary = Dictionary(uniqueKeysWithValues: elements) as? T {
            self.init(mode: .equalTo(dictionary))
        } else {
            fatalError("Unsupported dictionary literal for \(T.self)")
        }
    }
}

// MARK: - AnyArgumentMatcher

// Type-erased protocol
protocol AnyArgumentMatcher: Sendable {
    /// Indicates whether this matcher matches the value of `other`.
    func matches(_ other: Any?) -> Bool
}
#endif
