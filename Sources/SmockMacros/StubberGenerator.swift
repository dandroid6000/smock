//
//  implementation.swift
//  Smock
//
//  Created by Dan Kane on 11/9/26.
//

import SwiftSyntax

/// Generates the `DeclSyntax` for a StubBuilder based on a protocol.
struct StubberGenerator {
    /// e.g., `MyServiceStubBuilder`
    let name: String
    /// e.g., `MyServiceStubBuilder<Int>` (no inheritance)
    let nameWithGenerics: String
    /// The full `DeclSyntax` for the stubber.
    let implementation: DeclSyntax

    static func generate(from protocolDecl: ProtocolDeclSyntax) -> StubberGenerator {
        let protocolName = protocolDecl.name.text

        var genericTypes: [GenericType] = []
        let stubbers = protocolDecl.memberBlock.members.compactMap { member -> String? in
            if let funcDecl = member.decl.as(FunctionDeclSyntax.self) {
                return transform(funcDecl, protocolName: protocolName, mockName: protocolDecl.mockName)
            } else if let varDecl = member.decl.as(VariableDeclSyntax.self) {
                return transform(varDecl, protocolName)
            } else if let subDecl = member.decl.as(SubscriptDeclSyntax.self) {
                return transform(subDecl, protocolName)
            } else {
                // Associated type -> Generic
                if let associatedType = member.decl.as(AssociatedTypeDeclSyntax.self) {
                    genericTypes.append(GenericType(associatedType: associatedType))
                }
                return nil
            }
        }

        let dropProtocol = protocolName.hasSuffix("Protocol") ? 8 : 0
        let className = "\(protocolName.dropLast(dropProtocol))StubBuilder"
        let genericClause = genericTypes.clause(withInheritance: true)
        let stubber = """
        #if DEBUG
        /// - Warning: This class is used by generated code and is not intended to be instantiated manually.
        nonisolated struct \(className)\(genericClause) {
            static var mock: Smock<any \(protocolName)> { SmockStatic[(any \(protocolName)).self] }
        
            let mock: Smock<any \(protocolName)>
            
            init(mock: Smock<any \(protocolName)>) {
                self.mock = mock
            }\(stubbers.joined())
        }
        #endif
        """

        return .init(
            name: className,
            nameWithGenerics: "\(className)\(genericTypes.clause())",
            implementation: DeclSyntax(stringLiteral: stubber)
        )
    }

    private static func transform(_ function: FunctionDeclSyntax, protocolName: String, mockName: String) -> String {
        let parameters = function.signature.parameterClause.parameters
        let returnType = function.signature.returnClause?.type.withSelf(as: mockName).trimmedDescription ?? "Void"

        let paramMatchers: String = parameters
            .map {
                let secondName = if let name = $0.secondName { " \(name.text)" } else { "" }
                var type = $0.type.withSelf(as: mockName).cleanedDescription()
                // Stub varargs as arrays
                if $0.ellipsis != nil {
                    type = "[\(type)]"
                }
                return "\($0.firstName.text)\(secondName): ArgumentMatcher<\(type)>"
            }
            .joined(separator: ", ")

        // Pass parameters if present
        let paramNames = parameters.map { parameter in
            parameter.secondName?.text ?? parameter.firstName.text
        }
        let paramCapture = if paramNames.isEmpty { "" } else {
            ", params: \(paramNames.joined(separator: ", "))"
        }

        // Determine builder type (e.g. async/throwing)
        var builderType = "ReturnBuilder<any \(protocolName), \(returnType)>"
        if function.isThrowing {
            builderType = "Throwing" + builderType
        }
        if function.isAsync {
            builderType = "Async" + builderType
        }

        let staticKeyword = function.isStatic ? "static " : ""

        let signature = function.memberSignature(selfType: mockName) // includes generics, etc.
        let name = if let parensIndex = signature.firstIndex(of: "(") {
            String(signature.prefix(upTo: parensIndex))
        } else {
            signature
        }

        let whereClause = if let clause = function.genericWhereClause {
            " \(clause.description)"
        } else {
            ""
        }

        let matcherComment = parameters.isEmpty ? "" : "accepts argument matchers for each parameter and "
        return """


        /// A duplicate protocol implementation which \(matcherComment)returns a stub builder.
        \(staticKeyword)func \(name)(\(paramMatchers)) -> \(builderType)\(whereClause) {
            \(builderType)(mock: mock, signature: "\(signature)"\(paramCapture))
        }
    """
    }

    private static func transform(_ property: VariableDeclSyntax, _ protocolName: String) -> String {
        guard
            let binding = property.bindings.first,
            let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
            let type = binding.typeAnnotation?.type.trimmedDescription
                else {
            return ""
        }

        let staticKeyword = property.isStatic ? "static " : ""
        let (isThrowing, isAsync) = binding.accessorBlock.extractEffects()

        // Determine builder type (e.g. async/throwing)
        var builderType = "ReturnBuilder<any \(protocolName), \(type)>"
        if isThrowing {
            builderType = "Throwing" + builderType
        }
        if isAsync {
            builderType = "Async" + builderType
        }

        return """


        /// A duplicate protocol implementation which returns a stub builder.
        \(staticKeyword)var \(identifier): \(builderType) {
            \(builderType)(mock: mock, signature: "\(identifier)")
        }
    """
    }

    private static func transform(_ subscriptDecl: SubscriptDeclSyntax, _ protocolName: String) -> String {
        let parameters = subscriptDecl.parameterClause.parameters
        let returnType = subscriptDecl.returnClause.type.trimmedDescription

        let paramMatchers: String = parameters
            .map {
                let secondName = if let name = $0.secondName { " \(name.text)" } else { "" }
                var type = $0.type.cleanedDescription()
                // Stub varargs as arrays
                if $0.ellipsis != nil {
                    type = "[\(type)]"
                }
                return "\($0.firstName.text)\(secondName): ArgumentMatcher<\(type)>"
            }
            .joined(separator: ", ")

        // Pass parameters if present
        let paramNames = parameters.map { parameter in
            parameter.secondName?.text ?? parameter.firstName.text
        }
        let paramCapture = if paramNames.isEmpty { "" } else {
            ", params: \(paramNames.joined(separator: ", "))"
        }

        let staticKeyword = subscriptDecl.isStatic ? "static " : ""
        let (isThrowing, isAsync) = subscriptDecl.accessorBlock.extractEffects()

        // Determine builder type (e.g. async/throwing)
        var builderType = "ReturnBuilder<any \(protocolName), \(returnType)>"
        if isThrowing {
            builderType = "Throwing" + builderType
        }
        if isAsync {
            builderType = "Async" + builderType
        }

        let signature = subscriptDecl.memberSignature // includes generics, etc.
        let name = if let parensIndex = signature.firstIndex(of: "(") {
            String(signature.prefix(upTo: parensIndex))
        } else {
            signature
        }

        let whereClause = if let clause = subscriptDecl.genericWhereClause {
            " \(clause.description)"
        } else {
            ""
        }

        return """


        /// A duplicate protocol implementation which accepts argument matchers for each parameter and returns a stub builder.
        \(staticKeyword)\(name)(\(paramMatchers)) -> \(builderType)\(whereClause) {
            \(builderType)(mock: mock, signature: "\(signature)"\(paramCapture))
        }
    """
    }
}

private extension Optional<AccessorBlockSyntax> {
    /// Indicates whether the accessor block has `async` and/or `throws` on the getter.
    func extractEffects() -> (isThrowing: Bool, isAsync: Bool) {
        var isThrowing = false
        var isAsync = false
        if case .accessors(let accessors) = self?.accessors,
           let getter = accessors.first(where: { $0.accessorSpecifier.tokenKind == .keyword(.get) }) {
            isThrowing = getter.effectSpecifiers?.throwsClause != nil
            isAsync = getter.effectSpecifiers?.asyncSpecifier != nil
        }
        return (isThrowing, isAsync)
    }
}
