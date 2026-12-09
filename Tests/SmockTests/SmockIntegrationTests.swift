//
//  SmockIntegrationTests.swift
//  Smock
//
//  Created by Dan Kane on 11/1/26.
//

import Testing

@testable import Smock

struct SmockIntegrationTests {

    let mock = ExampleServiceMock()

    // MARK: - Strict/Relaxed

    @Test func `strict mock should crash for Void calls with no stub`() async throws {
        await #expect(processExitsWith: .failure) {
            // Arrange
            let mock = ExampleServiceMock() // Cannot capture external object
            // Act
            mock.voidMethod()
        }
    }

    @Test func `strict mock should crash for Optional calls with no stub`() async throws {
        await #expect(processExitsWith: .failure) {
            // Arrange
            let mock = ExampleServiceMock() // Cannot capture external object
            // Act
            _ = mock.optionalMethod()
        }
    }

    @Test func `strict mock should crash for non-Optional calls with no stub`() async throws {
        await #expect(processExitsWith: .failure) {
            // Arrange
            let mock = ExampleServiceMock() // Cannot capture external object
            // Act
            _ = mock.returningMethod()
        }
    }

    @Test func `relaxed mock should run Void calls with no stub`() async throws {
        // Arrange - no stubs
        let relaxedMock = ExampleServiceMock(relaxed: true)
        // Act - method does not fail
        relaxedMock.voidMethod()
    }

    @Test func `relaxed mock should return nil for Optional calls with no stub`() async throws {
        // Arrange - no stubs
        let relaxedMock = ExampleServiceMock(relaxed: true)
        // Act
        let result = relaxedMock.optionalMethod()
        // Assert
        #expect(result == nil)
    }

    @Test func `relaxed mock should crash for non-Optional calls with no stub`() async throws {
        await #expect(processExitsWith: .failure) {
            // Arrange
            let relaxedMock = ExampleServiceMock(relaxed: true) // Cannot capture external object
            // Act
            _ = relaxedMock.returningMethod()
        }
    }

    // MARK: - Stubbing

    @Test func `mock should return single response every time`() async throws {
        // Arrange
        let value = "one"

        when(mock).readOnlyProperty.then(return: value)

        // Act
        let read1 = mock.readOnlyProperty
        let read2 = mock.readOnlyProperty

        // Assert value is returned each time property is accessed
        #expect(read1 == value)
        #expect(read2 == value)
    }

    @Test func `mock should return ordered responses, repeating last`() async throws {
        // Arrange
        let value1 = "one"
        let value2 = "two"

        when(mock).readOnlyProperty
            .then(return: value1)
            .then(return: value2)

        // Act
        let read1 = mock.readOnlyProperty
        let read2 = mock.readOnlyProperty
        let read3 = mock.readOnlyProperty

        // Assert values are returned, repeating last
        #expect(read1 == value1)
        #expect(read2 == value2)
        #expect(read3 == value2)
    }

    @Test func `mock should use newer stub groups over older ones`() async throws {
        // Arrange
        let value1 = "one"
        let value2 = "two"

        when(mock).readOnlyProperty.then(return: value1)
        when(mock).readOnlyProperty.then(return: value2)

        // Act
        let read1 = mock.readOnlyProperty
        let read2 = mock.readOnlyProperty

        // Assert only value2 is returned
        #expect(read1 == value2)
        #expect(read2 == value2)
    }

    @Test func `mock should fall back to less restrictive stub groups`() async throws {
        // Arrange
        let value1 = "one"
        let value2 = "two"
        let value3 = "three"

        when(mock).paramAndReturn(param: .equalTo(1)).then(return: value1) // shadowed by .any() on next line
        when(mock).paramAndReturn(param: .any()).then(return: value2)
        when(mock).paramAndReturn(param: .equalTo(2)).then(return: value3)

        // Act
        let read1 = mock.paramAndReturn(param: 1)
        let read2 = mock.paramAndReturn(param: 2)
        let read3 = mock.paramAndReturn(param: 3)

        // Assert
        #expect(read1 == value2) // relaxed match, shadows .equalTo(1)
        #expect(read2 == value3) // exact match
        #expect(read3 == value2) // relaxed match
    }

    @Test func `mock should run answer block at call time`() async throws {
        // Arrange
        let answer = "answer"
        let didInvokeAnswer = SendableBox(false)
        when(mock).readOnlyProperty.then {
            didInvokeAnswer.value = true
            return answer
        }

        // Act
        #expect(didInvokeAnswer.value == false) // not invoked yet
        let read1 = mock.readOnlyProperty

        // Assert
        #expect(didInvokeAnswer.value == true)
        #expect(read1 == answer)
    }

    @Test func `mock should track overloaded methods separately`() async throws {
        // Arrange
        when(mock).overloadedReturn().thenReturn()
        when(mock).overloadedReturn().then(return: "value")
        when(mock).overloadedReturn().then(return: 1)

        // Act
        mock.overloadedReturn() as Void
        let stringValue = mock.overloadedReturn() as String
        let intValue = mock.overloadedReturn() as Int

        // Assert
        #expect(stringValue == "value")
        #expect(intValue == 1)
        verify(mock).overloadedReturn().wasCalled(returning: Void.self, .exactly(1))
        verify(mock).overloadedReturn().wasCalled(returning: String.self, .exactly(1))
        verify(mock).overloadedReturn().wasCalled(returning: Int.self, .exactly(1))
    }

    @Test func `mock should track overloaded params separately`() async throws {
        // Arrange
        when(mock).overloadedParam(param: .any(String.self)).thenReturn()
        when(mock).overloadedParam(param: .any(Int.self)).thenReturn()

        // Act
        mock.overloadedParam(param: "value")
        mock.overloadedParam(param: 1)

        // Assert - methods are tracked separately
        verify(mock).overloadedParam(param: .any(String.self)).wasCalled(.exactly(1))
        verify(mock).overloadedParam(param: .any(Int.self)).wasCalled(.exactly(1))
    }

    @Test func `mock supports stubbing variadic methods`() async throws {
        // Arrange
        when(mock).variadic(.any()).thenReturn()

        // Act
        mock.variadic(1, 2, 3)
        mock.variadic(1, 2)

        // Assert
        verify(mock).variadic([1, 2, 3]).wasCalled(.exactly(1))
        verify(mock).variadic([1, 2]).wasCalled(.exactly(1))
    }

    @Test func `mock should throw when stubbed`() async throws {
        // Arrange
        when(mock).throwingProperty
            .then(throw: TestError.expected)
            .then { throw TestError.another }
        when(mock).throwingMethod()
            .thenReturn()
            .then(throw: TestError.expected)
            .then { throw TestError.another }
            .then { /* no-op */ }

        // Act/Assert
        #expect(throws: TestError.expected) {
            try mock.throwingProperty // then(throw:)
        }
        #expect(throws: TestError.another) {
            try mock.throwingProperty // then { throw }
        }

        try mock.throwingMethod() // thenReturn
        #expect(throws: TestError.expected) {
            try mock.throwingMethod() // then(throw:)
        }
        #expect(throws: TestError.another) {
            try mock.throwingMethod() // then { throw }
        }
        try mock.throwingMethod() // then
        try mock.throwingMethod() // then (continued)
    }

    @Test func `mock should await when async`() async throws {
        // Arrange
        let clock = ContinuousClock()
        when(mock).asyncProperty
            .then(return: 0)
            .then {
                // Return the duration of execution (>= 1)
                let start = clock.now
                try? await Task.sleep(for: .seconds(1)) // CANNOT THROW HERE
                let duration = clock.now - start
                return Int(duration.components.seconds)
            }
        when(mock).asyncThrowingProperty
            .then(throw: TestError.expected)
            .then { throw TestError.another }
            .then {
                try await Task.sleep(for: .milliseconds(100)) // CAN THROW HERE
                return "awaited"
            }
        when(mock).asyncThrowingMethod()
            .then(throw: TestError.expected)

        // Act
        let value = await mock.asyncProperty
        let duration = await mock.asyncProperty

        await #expect(throws: TestError.expected) {
            try await mock.asyncThrowingProperty
        }
        await #expect(throws: TestError.another) {
            try await mock.asyncThrowingProperty
        }
        let awaited = try await mock.asyncThrowingProperty

        await #expect(throws: TestError.expected) {
            try await mock.asyncThrowingMethod()
        }

        // Assert
        verify(mock).asyncProperty.wasRead()
        #expect(value == 0)
        #expect(duration == 1)
        #expect(awaited == "awaited")
    }

    @Test func `reset should clear stubbed data`() async throws {
        await #expect(processExitsWith: .failure) {
            let mock = ExampleServiceMock()
            when(mock).readOnlyProperty.then(return: "value")

            let value = mock.readOnlyProperty
            verify(mock).readOnlyProperty.wasRead()
            #expect(value == "value")

            reset(mock)

            // No longer stubbed
            _ = mock.readOnlyProperty
        }
    }

    // MARK: - Args

    @Test func `mock should provide arguments as input to answers`() async throws {
        // Arrange
        when(mock).twoArgMethod(.any(), .any()).then { args in
            // Assert
            let first: String = args[0]
            let second = args.getInt(at: 1)
            #expect(first == "not empty")
            #expect(second == 0)
        }

        // Act
        mock.twoArgMethod("not empty", 0)
    }

    @Test func `mock should crash for incorrect argument type`() async throws {
        await #expect(processExitsWith: .failure) {
            // Arrange
            let mock = ExampleServiceMock() // Cannot capture external object
            when(mock).twoArgMethod(.any(), .any()).then { args in
                // Assert
                _ = args[0] as Int // should be String
            }

            // Act
            mock.twoArgMethod("not empty", 0)
        }
    }

    // MARK: - Verification

    @Test func `mock should fail verification if property is not read`() {
        withKnownIssue {
            // Act - write, but no read
            mock.readWriteProperty = "new value"
            verify(mock).readWriteProperty.wasRead()
        }
    }

    @Test func `mock should fail verification if property is not set`() {
        withKnownIssue {
            // Arrange
            when(mock).readWriteProperty.then(return: "value")

            // Act - read, but no write
            _ = mock.readWriteProperty
            verify(mock).readWriteProperty.wasSet()
        }
    }

    @Test func `mock should fail verification if method is not called`() {
        withKnownIssue {
            // Act - no calls
            verify(mock).voidMethod().wasCalled()
        }
    }

    @Test func `mock should track and verify property reads`() async throws {
        // Arrange
        when(mock).readOnlyProperty.then(return: "value")

        // Act
        _ = mock.readOnlyProperty
        _ = mock.readOnlyProperty

        // Assert
        verify(mock).readOnlyProperty.wasRead(.exactly(2))
    }

    @Test func `mock should track and verify property writes`() async throws {
        // Act
        mock.readWriteProperty = "new value"
        mock.readWriteProperty = "another value"

        // Assert
        verify(mock).readWriteProperty.wasRead(.never) // distinct from writes

        // No param matches all writes
        verify(mock).readWriteProperty.wasSet(.exactly(2))

        // Explicit param only matches exact case
        verify(mock).readWriteProperty.wasSet(to: "another value", .exactly(1))

        // Captured param reports values
        let captor = ArgumentCaptor<String>()
        verify(mock).readWriteProperty.wasSet(to: captor.capture())
        #expect(try captor.value == "another value")
        #expect(captor.allValues == ["new value", "another value"])
    }

    @Test func `mock should track and verify method calls`() async throws {
        // Arrange
        // Invalid captor context, behaves like .any(), but doesn't capture
        let invalidCaptor = ArgumentCaptor<String>()
        withKnownIssue {
            // Invoking capture() when stubbing posts a warning
            when(mock).twoArgMethod(invalidCaptor.capture(), .any()).thenReturn()
        }

        // Act
        mock.twoArgMethod("one", 1)
        mock.twoArgMethod("two", 1)
        mock.twoArgMethod("three", 4)

        // Assert
        let captor = ArgumentCaptor<String>()
        verify(mock).twoArgMethod(captor.capture(), .any()).wasCalled(.exactly(3))
        #expect(try captor.value == "three")
        #expect(captor.allValues == ["one", "two", "three"])

        // Same captor resets on next use
        verify(mock).twoArgMethod(captor.capture(), 1).wasCalled(.exactly(2))
        #expect(try captor.value == "two")
        #expect(captor.allValues == ["one", "two"])

        verify(mock).twoArgMethod("three", 4).wasCalled(.exactly(1))
        verify(mock).twoArgMethod("three", 1).wasCalled(.never)

        // Invalid captor should report and throw
        #expect(throws: InvalidCaptureContext.self) {
            _ = try invalidCaptor.value
        }
    }

    @Test func `mock should track and verify subscripts`() async throws {
        // Arrange
        // Invalid captor context, behaves like .any(), but doesn't capture
        let invalidCaptor = ArgumentCaptor<Int>()
        withKnownIssue {
            // Invoking capture() when stubbing posts a warning
            when(mock)[invalidCaptor.capture()].then(return: "one")
        }
        when(mock)[.any()].then(return: 2)

        // Act
        #expect(mock[1] == "one")
        #expect(mock["two"] == 2)
        mock["three"] = 3

        // Assert
        let captor = ArgumentCaptor<String>()
        verify(mock)[1].wasRead()
        verify(mock)[captor.capture()].wasRead()
        verify(mock)["three"].wasSet(to: 3)

        // Confirm capture
        #expect(try captor.value == "two")

        // Invalid captor should report and throw
        #expect(throws: InvalidCaptureContext.self) {
            _ = try invalidCaptor.value
        }
    }

    @Test func `mock should track verified calls and verify no more interactions`() async throws {
        // Arrange
        when(mock).twoArgMethod(.any(), .any()).thenReturn()

        // Act
        mock.twoArgMethod("one", 1)
        mock.twoArgMethod("two", 1)
        mock.twoArgMethod("three", 4)

        // Assert - verification 'verifies' in order
        let result1 = verify(mock).twoArgMethod(.any(), .any()).wasCalled()
        let call1 = try #require(result1.call)
        #expect(call1.isVerified)

        withKnownIssue {
            verifyNoMoreInteractions(mock)
        }

        // Verify again, 'verifies' next one
        let result2 = verify(mock).twoArgMethod(.any(), 1).wasCalled()
        let call2 = try #require(result2.call)
        #expect(call2.isVerified)

        withKnownIssue {
            verifyNoMoreInteractions(mock)
        }

        // Verify again, 'verifies' last one
        let result3 = verify(mock).twoArgMethod("three", 4).wasCalled()
        let call3 = try #require(result3.call)
        #expect(call3.isVerified)

        // Additional verifications continue returning the last verified call
        let result4 = verify(mock).twoArgMethod(.any(), .any()).wasCalled()
        let call4 = try #require(result4.call)
        #expect(call3.timestamp == call4.timestamp)

        // No more
        verifyNoMoreInteractions(mock)
    }

    @Test func `mock should verify no interactions`() async throws {
        verifyNoInteractions(mock)
    }

    @Test func `mock should fail to verify no interactions`() async throws {
        // Arrange
        when(mock).voidMethod().thenReturn()

        // Act
        mock.voidMethod()

        // Assert
        withKnownIssue {
            verifyNoInteractions(mock)
        }
    }

    @Test func `mock should verify order of interactions`() async throws {
        // Arrange
        mock.relaxed = true
        when(mock).readOnlyProperty.then(return: "value")

        // Act
        _ = mock.optionalMethod() // 1
        _ = mock.readOnlyProperty // 2
        mock.voidMethod() // 3

        // Assert
        inOrder {
            verify(mock).optionalMethod().wasCalled() // 1
            verify(mock).readOnlyProperty.wasRead() // 2
            verify(mock).voidMethod().wasCalled() // 3
        }

        withKnownIssue {
            inOrder {
                verify(mock).optionalMethod().wasCalled() // 1
                verify(mock).voidMethod().wasCalled() // 3 - still in order
                verify(mock).readOnlyProperty.wasRead() // 2 - out of order here
            }
        }

        withKnownIssue {
            inOrder {
                verify(mock).readOnlyProperty.wasRead() // 2
                verify(mock).voidMethod().wasCalled() // 3 - still in order
                verify(mock).optionalMethod().wasCalled() // 1 - out of order here
            }
        }
    }

    @Test func `inOrder verification should support multiple mocks`() async throws {
        // Arrange
        let anotherMock = AnotherServiceMock()
        when(anotherMock).anotherProperty.then(return: 1)
        when(mock).readOnlyProperty.then(return: "value")

        // Act
        _ = mock.readOnlyProperty
        _ = anotherMock.anotherProperty

        // Assert
        inOrder {
            verify(mock).readOnlyProperty.wasRead()
            verify(anotherMock).anotherProperty.wasRead()
        }

        withKnownIssue {
            inOrder {
                verify(anotherMock).anotherProperty.wasRead()
                verify(mock).readOnlyProperty.wasRead()
            }
        }
    }
}
