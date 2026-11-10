import SwiftCompilerPlugin
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

@main
struct SmockPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        MockableMacro.self
    ]
}

enum MockableError: Swift.Error, CustomStringConvertible {
    case notAProtocol

    var description: String {
        switch self {
        case .notAProtocol: "This macro can only be applied to protocol declarations"
        }
    }
}

public struct MockableMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        // If attached to a protocol, generate the mock, etc.
        if let protocolDecl = declaration.as(ProtocolDeclSyntax.self) {
            return generate(for: protocolDecl)
        }

        throw MockableError.notAProtocol
    }

    private static func generate(for protocolDecl: ProtocolDeclSyntax) -> [DeclSyntax] {

        let mock = MockGenerator.generate(from: protocolDecl)
        let stubber = StubberGenerator.generate(from: protocolDecl)
        let verifier = VerifierGenerator.generate(from: protocolDecl)

        let whenFunctions = """
        #if DEBUG
        /// Creates a stub builder associated with the given mock.
        func when\(mock.genericsWithInheritance)(_ mock: \(mock.nameWithGenerics)) -> \(stubber.nameWithGenerics) {
            \(stubber.name)(mock: mock)
        }

        /// Creates a stub builder associated with the given static mock.
        func when\(mock.genericsWithInheritance)(_ static: \(mock.nameWithGenerics).Type) -> \(stubber.nameWithGenerics).Type {
            \(stubber.name).self
        }
        #endif
        """

        let verifyFunctions = """
        #if DEBUG
        /// Creates a verifier associated with the given mock.
        func verify\(mock.genericsWithInheritance)(_ mock: \(mock.nameWithGenerics)) -> \(verifier.nameWithGenerics) {
            \(verifier.name)(mock: mock)
        }

        /// Creates a verifier associated with the given static mock.
        func verify\(mock.genericsWithInheritance)(_ static: \(mock.nameWithGenerics).Type) -> \(verifier.nameWithGenerics).Type {
            \(verifier.name).self
        }
        #endif
        """

        return [
            mock.implementation,
            stubber.implementation,
            verifier.implementation,
            DeclSyntax(stringLiteral: whenFunctions),
            DeclSyntax(stringLiteral: verifyFunctions)
        ]
    }
}
