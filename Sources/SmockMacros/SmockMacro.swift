import SwiftCompilerPlugin
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

@main
struct SmockPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        MockableMacro.self
    ]
}

public struct MockableMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        if let protocolDecl = declaration.as(ProtocolDeclSyntax.self) {
            // If attached to a protocol, generate the mock, etc.
            return generateMock(for: protocolDecl)
        } else {
            // Otherwise generate a protocol for the type
            let prot = try ProtocolGenerator.generate(from: declaration)

            // Surface any other diagnostics
            prot.diagnostics.forEach {
                context.diagnose($0)
            }

            // Early exit for testing w/o generating the full mock set (tested separately)
            if case .argumentList(let arguments) = node.arguments,
               let skipMocks = arguments.first?.expression.as(BooleanLiteralExprSyntax.self),
               skipMocks.literal.tokenKind == .keyword(.true) {
                return [DeclSyntax(prot.implementation)]
            }

            // Then generate the mock
            let mocks: [DeclSyntax] = generateMock(for: prot.implementation)

            // Ensure the protocol is applied or generate a diagnostic
            if let applyProtocolDiagnostic = ApplyProtocolDiagnostic.diagnostic(for: declaration, protocolName: prot.name) {
                context.diagnose(applyProtocolDiagnostic)
            }

            return [DeclSyntax(prot.implementation)] + mocks
        }
    }

    private static func generateMock(for protocolDecl: ProtocolDeclSyntax) -> [DeclSyntax] {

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
