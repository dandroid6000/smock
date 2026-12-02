//
//  Mockable.swift
//  Smock
//
//  Created by Dan Kane on 9/28/26.
//

/// Marks this type as `Mockable`, generating associated types including a `Mock`, `StubBuilder`, and `Verifier`, as well as typed functions
/// for generating instances. If attached to a non-protocol type, a `Protocol` will be generated as well.
///
/// Mock code is conditionally compiled for DEBUG builds only, as it are intended to be used in tests only. If a protocol is generated, it
/// will not be conditional.
@attached(
    peer,
    names:
        suffixed(Protocol), // Generated when attached to a non-protocol type
        suffixed(Mock),
        suffixed(StubBuilder),
        suffixed(Verifier),
        named(when),
        named(verify)
)
public macro Mockable() = #externalMacro(module: "SmockMacros", type: "MockableMacro")

/// An internal variant which passes values used for testing.
@attached(
    peer,
    names:
        suffixed(Protocol),
        suffixed(Mock),
        suffixed(StubBuilder),
        suffixed(Verifier),
        named(when),
        named(verify)
)
internal macro Mockable(
    generateProtocolOnly: Bool // skips generating the mock and associated classes to simplify testing
) = #externalMacro(module: "SmockMacros", type: "MockableMacro")
