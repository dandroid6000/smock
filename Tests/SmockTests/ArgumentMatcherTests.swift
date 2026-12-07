//
//  ArgumentMatcherTests.swift
//  Smock
//
//  Created by Dan Kane on 9/19/26.
//

import Testing

@testable import Smock

struct ArgumentMatcherTests {
    @Test func `literal values should initialize in .equalTo(_) mode`() async throws {
        let boolMatcher: ArgumentMatcher = true
        guard case .equalTo(true) = boolMatcher.mode else {
            Issue.record("Incorrect matcher mode")
            return
        }

        let intMatcher: ArgumentMatcher = 2
        guard case .equalTo(2) = intMatcher.mode else {
            Issue.record("Incorrect matcher mode")
            return
        }

        let floatMatcher: ArgumentMatcher<Float> = 2.5
        guard case .equalTo(2.5) = floatMatcher.mode else {
            Issue.record("Incorrect matcher mode")
            return
        }

        let doubleMatcher: ArgumentMatcher<Double> = 5.2
        guard case .equalTo(5.2) = doubleMatcher.mode else {
            Issue.record("Incorrect matcher mode")
            return
        }

        let stringMatcher: ArgumentMatcher = "value"
        guard case .equalTo("value") = stringMatcher.mode else {
            Issue.record("Incorrect matcher mode")
            return
        }

        let arrayMatcher: ArgumentMatcher<[Int]> = [1, 2, 3]
        guard case .equalTo([1, 2, 3]) = arrayMatcher.mode else {
            Issue.record("Incorrect matcher mode")
            return
        }

        let dictMatcher: ArgumentMatcher<[String: Int]> = ["one": 1]
        guard case .equalTo(["one": 1]) = dictMatcher.mode else {
            Issue.record("Incorrect matcher mode")
            return
        }
    }

    @Test func `any(_) matcher should match any value of the same type`() async throws {
        // Arrange
        let intMatcher: ArgumentMatcher<Int> = .any()
        let stringMatcher = ArgumentMatcher.any(String.self)
        let customMatcher = ArgumentMatcher.any(CustomClass.self)
        let optionalMatcher = ArgumentMatcher<Float?>.any()

        // Act/Assert
        #expect(intMatcher.matches(1))
        #expect(intMatcher.matches(-2))
        #expect(intMatcher.matches(20))

        #expect(stringMatcher.matches("one"))
        #expect(stringMatcher.matches("two"))
        #expect(stringMatcher.matches("three"))

        #expect(customMatcher.matches(CustomClass(a: "a")))
        #expect(customMatcher.matches(CustomClass(a: "b")))
        #expect(customMatcher.matches(CustomClass(a: "c")))

        let float: Float = 2.5
        #expect(optionalMatcher.matches(float))
        #expect(optionalMatcher.matches(nil))

        // Different types fail
        #expect(!intMatcher.matches("one"))
        #expect(!intMatcher.matches(2.0))
        #expect(!intMatcher.matches(true))
        #expect(!intMatcher.matches(CustomClass(a: "a")))

        #expect(!stringMatcher.matches(1))
        #expect(!stringMatcher.matches(2.0))
        #expect(!stringMatcher.matches(true))
        #expect(!stringMatcher.matches(CustomClass(a: "a")))

        #expect(!customMatcher.matches(1))
        #expect(!customMatcher.matches("one"))
        #expect(!customMatcher.matches(2.0))
        #expect(!customMatcher.matches(true))

        #expect(!optionalMatcher.matches(true))
        #expect(!optionalMatcher.matches(1))
        #expect(!optionalMatcher.matches("one"))
        #expect(!optionalMatcher.matches(2.0)) // Float does NOT match Double
        #expect(!optionalMatcher.matches(CustomClass(a: "a")))
    }

    @Test func `matcher captures actual value`() async throws {
        let any = ArgumentMatcher<Int>.any()
        let equalTo = ArgumentMatcher<Int>.equalTo(2)

        #expect(throws: MatcherNotInvoked.self) {
            _ = try any.actual
        }

        #expect(throws: MatcherNotInvoked.self) {
            _ = try equalTo.actual
        }

        #expect(any.matches(1))
        #expect(try any.actual == 1)

        // Matcher fails, but can check actual
        #expect(!equalTo.matches(1))
        #expect(try equalTo.actual == 1)
    }

    @Test func `equalTo(_) matcher should match Equatable values`() async throws {
        let equalToInt = ArgumentMatcher.equalTo(1)
        #expect(equalToInt.matches(1))
        #expect(!equalToInt.matches(2))
        #expect(!equalToInt.matches("1"))

        let equalToString = ArgumentMatcher.equalTo("one")
        #expect(equalToString.matches("one"))
        #expect(!equalToString.matches("two"))
        #expect(!equalToString.matches(1))

        let optionalMatcherNil = ArgumentMatcher<Int?>.equalTo(nil)
        #expect(optionalMatcherNil.matches(nil))
        #expect(!optionalMatcherNil.matches(1))

        let optionalMatcherValue = ArgumentMatcher<Int?>.equalTo(1)
        #expect(optionalMatcherValue.matches(1))
        #expect(!optionalMatcherValue.matches(nil))
    }

    @Test func `equalTo(_) matcher should fall back to reference identity for non-Equatable types`() async throws {
        let instance1 = CustomClass(a: "one")
        let instance1b = instance1 // reference copy
        let instance2 = CustomClass(a: "one") // equal but not identical

        let equalToInstance1 = ArgumentMatcher.equalTo(instance1)
        #expect(equalToInstance1.matches(instance1b))

        // Does not match a different instance with the same values
        #expect(!equalToInstance1.matches(instance2))
    }
}

private final class CustomClass: Sendable {
    let a: String
    init(a: String) {
        self.a = a
    }
}
