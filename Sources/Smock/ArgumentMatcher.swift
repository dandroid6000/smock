//
//  ArgumentMatcher.swift
//  Smock
//
//  Created by Dan Kane on 6/16/26.
//

#if DEBUG
import IssueReporting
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

    internal enum Mode {
        case any
        case captor(
            onCapture: @Sendable (T) -> Void,
            onContext: @Sendable (ArgumentContext) -> Void
        )
        case equalTo(T) // Equatable types only
        case isNil      // Optional types only
        case sameAs(T)  // reference types only
    }

    internal let mode: Mode

    fileprivate init(mode: Mode) {
        self.mode = mode
    }

    func matches(_ other: Any?) -> Bool {
        // Ensure types match
        guard let typed = other as? T else { return false }

        return switch mode {
        case .any, .captor: true
        case .equalTo(let equatable as any Equatable): Self.isEqual(equatable, typed)
        case .isNil: (typed as? AnyOptional)?.isNil ?? false
        case .sameAs(let value as AnyObject): value === typed as AnyObject

        // .equalTo for non-Equatable values is prevented by the API
        case .equalTo: false
        }
    }

    func assignContext(_ context: ArgumentContext) {
        guard case .captor(_, let onContext) = mode else { return }

        onContext(context)
    }

    func capture(_ value: Any?) {
        // API design should force matching types
        guard let typed = value as? T, case .captor(let onCapture, _) = mode else { return }

        onCapture(typed)
    }

    /// Generic method to cast and compare Equatable types
    private static func isEqual<E: Equatable>(_ lhs: E, _ rhs: T) -> Bool {
        guard let rhsTyped = rhs as? E else { return false }
        return lhs == rhsTyped
    }
}

extension ArgumentMatcher where T: Equatable {
    /// Matches `Equatable` arguments equal to the provided value (`==` semantics).
    public static func equalTo(_ value: T) -> ArgumentMatcher<T> { .init(mode: .equalTo(value)) }
}

extension ArgumentMatcher where T: AnyObject {
    /// Matches arguments that provide the same reference as the value (`===` semantics).
    public static func sameAs(_ value: T) -> ArgumentMatcher<T> { .init(mode: .sameAs(value)) }
}

extension ArgumentMatcher: CustomStringConvertible {
    public var description: String {
        switch mode {
        case .any: ".any"
        case .captor: ".captor"
        case .equalTo(let value): "\(value)"
        case .isNil: "nil"
        case .sameAs(let value): "\(value)"
        }
    }
}

// MARK: Literal conformance

// e.g. `nil` is interpreted as `.isNil`
extension ArgumentMatcher: ExpressibleByNilLiteral where T: ExpressibleByNilLiteral {
    /// Matches `nil` arguments.
    ///
    /// - parameter type: The argument type. Defaults to `T.self`, but can be passed explicitly to disambiguate
    ///                   methods with overloaded argument types. 
    public static func isNil(_ type: T.Type = T.self) -> ArgumentMatcher<T> { .init(mode: .isNil) }

    public init(nilLiteral: Void) {
        self.init(mode: .isNil)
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
extension ArgumentMatcher: ExpressibleByArrayLiteral where T: ExpressibleByArrayLiteral, T.ArrayLiteralElement: Equatable {
    public init(arrayLiteral elements: T.ArrayLiteralElement...) {
        if let array = elements as? T {
            self.init(mode: .equalTo(array))
        } else {
            fatalError("Unsupported array literal for \(T.self)")
        }
    }
}

// e.g., `{"id":123}` is interpreted as `.equalTo({"id":123})`
extension ArgumentMatcher: ExpressibleByDictionaryLiteral where T: ExpressibleByDictionaryLiteral, T.Key: Hashable, T.Value: Equatable {
    public init(dictionaryLiteral elements: (T.Key, T.Value)...) {
        if let dictionary = Dictionary(uniqueKeysWithValues: elements) as? T {
            self.init(mode: .equalTo(dictionary))
        } else {
            fatalError("Unsupported dictionary literal for \(T.self)")
        }
    }
}

/// Indentifies the context in which an ``ArgumentMatcher`` is operating.
internal enum ArgumentContext {
    case stubbing
    case verifying
}

// MARK: - AnyOptional

/// Type-erased protocol applied to `Optional` to determine if the wrapped value is `nil`.
private protocol AnyOptional {
    /// Whether the wrapped value is `nil`.
    var isNil: Bool { get }
}

extension Optional: AnyOptional {
    var isNil: Bool { self == nil }
}

// MARK: - AnyArgumentMatcher

/// Type-erased protocol applied to `ArgumentMatcher`.
protocol AnyArgumentMatcher: Sendable {
    /// Indicates whether this matcher matches the value of `other`.
    func matches(_ other: Any?) -> Bool

    /// Forwards the given `value`, to the `onCapture` closure, if set.
    func capture(_ value: Any?)
}

extension [AnyArgumentMatcher] {
    /// Sets the `context` on each matcher, then wraps the pack in a type-erased array.
    static func from<each T: Sendable>(_ matchers: repeat ArgumentMatcher<each T>, context: ArgumentContext) -> Self {
        var array: [AnyArgumentMatcher] = []
        for matcher in repeat each matchers {
            matcher.assignContext(context)
            array.append(matcher)
        }
        return array
    }
}

// MARK: - ArgumentCaptor

/// The value must be captured before accessing the `captured` value.
public struct ArgumentNotCaptured: Error, CustomStringConvertible {
    public var description: String { "The argument has not yet been captured" }
}

/// ArgumentCaptor should only be used when verifying.
public struct InvalidCaptureContext: Error, CustomStringConvertible {
    public var description: String {
        "ArgumentCaptor.capture() should only be used when verifying. When stubbing, a captor will behave like .any() but will not capture values."
    }
}

/// A typed captor that captures actual argument values.
///
/// Invoke the `.capture()` method to obtain a specialized ``ArgumentMatcher`` that will populate this captor.
///
/// ```swift
/// let captor = ArgumentCaptor<Int>()
/// verify(mock).myMethod(captor.capture()).wasCalled()
/// #expect(try captor.value == 1)
/// ```
///
/// Subscripts arguments are captured similary; however, capturing property writes is done through `.wasSet(_)`.
///
/// ```swift
/// let subscriptCaptor = ArgumentCaptor<Int>()
/// verify(mock)[subscriptCaptor.capture()].wasRead()
/// #expect(try subscriptCaptor.value == 2)
///
/// let propertyCaptor = ArgumentCaptor<Int>()
/// verify(mock).aProperty.wasSet(to: propertyCaptor.capture())
/// #expect(try propertyCaptor.value == 3)
/// ```
public class ArgumentCaptor<T: Sendable>: @unchecked Sendable {
    struct State {
        var captured: [T] = []
        var isValidContext: Bool = true
    }

    /// The captured value.
    ///
    /// If the verified method was called multiple times, this will be the latest value.
    ///
    /// - throws:
    ///   - ``ArgumentNotCaptured`` if the verified method was never called.
    ///   - ``InvalidCaptureContext`` if `capture()` was invoked during stubbing instead of verifying.
    public var value: T {
        get throws {
            let state = _state.withLock { $0 }
            guard state.isValidContext else {
                throw InvalidCaptureContext()
            }

            guard let value = state.captured.last else {
                throw ArgumentNotCaptured()
            }

            return value
        }
    }

    /// All captured values. May be empty if the verified method was never called.
    public var allValues: [T] { _state.withLock { $0.captured } }

    /// Used by tests to validate state
    var isValidContext: Bool { _state.withLock { $0.isValidContext } }

    private let _state = Mutex(State())

    public init() {}

    /// Provides a specialized ``ArgumentMatcher``, equivalent to `.any()`, which updates the captured value when verified.
    ///
    /// **Example:**
    /// ```swift
    /// let captor = ArgumentCaptor<Int>()
    /// verify(mock).myMethod(captor.capture()).wasCalled()
    /// #expect(try captor.value == 1)
    /// ```
    ///
    /// Subscripts arguments are captured similary; however, capturing property writes is done through `.wasSet(_)`.
    ///
    /// ```swift
    /// let subscriptCaptor = ArgumentCaptor<Int>()
    /// verify(mock)[subscriptCaptor.capture()].wasRead()
    /// #expect(try subscriptCaptor.value == 2)
    ///
    /// let propertyCaptor = ArgumentCaptor<Int>()
    /// verify(mock).aProperty.wasSet(to: propertyCaptor.capture())
    /// #expect(try propertyCaptor.value == 3) 
    public func capture(
        fileID: StaticString = #fileID,
        filePath: StaticString = #filePath,
        line: UInt = #line,
        column: UInt = #column
    ) -> ArgumentMatcher<T> {
        // Reset state in case the captor is reused
        _state.withLock { $0.captured.removeAll() }

        // Construct the capturing matcher
        return .init(mode: .captor { [weak self] value in
            // Track the captured value
            self?._state.withLock { $0.captured.append(value) }
        } onContext: { [weak self] context in
            guard let self else { return }

            // Track if used in an invalid context (determines error type)
            let isValid = context == .verifying
            self._state.withLock { $0.isValidContext = isValid }

            // If invalid, report immediately
            if !isValid {
                reportIssue(
                    String(describing: InvalidCaptureContext()),
                    severity: .warning,
                    fileID: fileID,
                    filePath: filePath,
                    line: line,
                    column: column
                )
            }
        })
    }
}
#endif
