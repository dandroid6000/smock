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

/// A typed matcher that can be used to stub or verify mock behavior.
///
/// The matcher can be initialized by most literal types, or using the `.any` or `.equalTo(_:)` factories.
public struct ArgumentMatcher<T: Sendable>: AnyArgumentMatcher {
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
        case captor(@Sendable (T) -> Void)
        case equalTo(T)
    }

    internal let mode: Mode

    fileprivate init(mode: Mode) {
        self.mode = mode
    }

    func matches(_ other: Any?) -> Bool {
        // Ensure types match
        guard let typed = other as? T else { return false }

        switch mode {
        case .any, .captor:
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

    func capture(_ value: Any?) {
        // API design should force matching types
        guard let typed = value as? T, case .captor(let onCapture) = mode else { return }

        onCapture(typed)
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
        case .captor: ".captor"
        case .equalTo(let value): "\(value)"
        }
    }
}

// MARK: Literal conformance

// e.g. `nil` is interpreted as `.equalTo(nil)`
extension ArgumentMatcher: ExpressibleByNilLiteral where T: ExpressibleByNilLiteral {
    public init(nilLiteral: Void) {
        self.init(mode: .equalTo(nil))
    }
}

// e.g., `true` is interpreted as `.equalTo(true)`
extension ArgumentMatcher: ExpressibleByBooleanLiteral where T == BooleanLiteralType {
    public init(booleanLiteral value: BooleanLiteralType) {
        self.init(mode: .equalTo(value))
    }
}

// e.g., `2` is interpreted as `.equalTo(2)`
extension ArgumentMatcher: ExpressibleByIntegerLiteral where T == IntegerLiteralType {
    public init(integerLiteral value: IntegerLiteralType) {
        self.init(mode: .equalTo(value))
    }
}

// e.g., `1.5` is interpreted as `.equalTo(1.5)`
// Note: Using T: BinaryFloatingPoint to cover both Float and Double
extension ArgumentMatcher: ExpressibleByFloatLiteral where T: BinaryFloatingPoint {
    public init(floatLiteral value: FloatLiteralType) {
        // Invoke T.init to cast to the correct type
        self.init(mode: .equalTo(T(value)))
    }
}

// e.g., `"foo"` is interpreted as `.equalTo("foo")`
extension ArgumentMatcher: ExpressibleByStringLiteral, ExpressibleByExtendedGraphemeClusterLiteral, ExpressibleByUnicodeScalarLiteral where T == StringLiteralType {
    public init(stringLiteral value: StringLiteralType) {
        self.init(mode: .equalTo(value))
    }

    public init(extendedGraphemeClusterLiteral value: StringLiteralType) {
        self.init(mode: .equalTo(value))
    }

    public init(unicodeScalarLiteral value: StringLiteralType) {
        self.init(mode: .equalTo(value))
    }
}

// e.g., `[1,2,3]` is interpreted as `.equalTo([1,2,3])`
extension ArgumentMatcher: ExpressibleByArrayLiteral where T: ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: T.ArrayLiteralElement...) {
        if let array = elements as? T {
            self.init(mode: .equalTo(array))
        } else {
            fatalError("Unsupported array literal for \(T.self)")
        }
    }
}

// e.g., `{"id":123}` is interpreted as `.equalTo({"id":123})`
extension ArgumentMatcher: ExpressibleByDictionaryLiteral where T: ExpressibleByDictionaryLiteral, T.Key: Hashable {
    public init(dictionaryLiteral elements: (T.Key, T.Value)...) {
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

    /// Forwards the given `value`, to the `onCapture` closure, if set.
    func capture(_ value: Any?)
}

// MARK: - ArgumentCaptor

/// The value must be captured before accessing the `captured` value.
struct ArgumentNotCaptured: Error, CustomStringConvertible {
    var description: String { "The argument has not yet been captured" }
}

/// A typed captor that captures actual argument values.
///
/// Invoke the `.capture()` method to obtain a specialized ``ArgumentMatcher`` that will populate this captor.
///
/// ```swift
/// let captor = ArgumentCaptor<Int>()
/// verify(mock).myMethod(captor.capture()).wasCalled()
/// #expect(try captor.captured == 1)
/// ```
public class ArgumentCaptor<T: Sendable>: @unchecked Sendable {
    /// The captured value.
    ///
    /// If the verified method was called multiple times, this will be the latest value.
    ///
    /// - throws: ``ArgumentNotCaptured`` if the verified method was never called.
    public var captured: T {
        get throws {
            guard let value = _captured.withLock({ $0 }).last else {
                throw ArgumentNotCaptured()
            }

            return value
        }
    }

    /// All captured values. May be empty if the verified method was never called.
    public var allCaptured: [T] { _captured.withLock { $0 } }

    private let _captured = Mutex<[T]>([])

    public init() {}

    /// Provides a specialized ``ArgumentMatcher``, equivalent to `.any()`, which updates the captured value when verified.
    ///
    /// **Example:**
    /// ```swift
    /// let captor = ArgumentCaptor<Int>()
    /// verify(mock).myMethod(captor.capture()).wasCalled()
    /// #expect(try captor.captured == 1)
    /// ```
    public func capture() -> ArgumentMatcher<T> {
        .init(mode: .captor { [weak self] value in
            self?._captured.withLock { $0.append(value) }
        })
    }
}

#endif
