//
//  ApplyProtocolDiagnostic.swift
//  Smock
//
//  Created by Dan Kane on 11/16/26.
//

import SwiftSyntax
import SwiftDiagnostics

/// Indicates that the protocol generated when `@Mockable` is applied to a non-protocol type is not applied.
struct ApplyProtocolDiagnostic: MockableDiagnostic {
    let message: String = "The generated protocol is not applied to the annotated type."
    let severity: DiagnosticSeverity = .warning

    /// Produces a Diagnostic with a FixIt to add a missing type annotation to a variable binding.
    static func diagnostic(for declaration: any DeclSyntaxProtocol, protocolName: String) -> Diagnostic? {
        guard let declaration = declaration.asProtocol(DeclGroupSyntax.self) else {
            return nil
        }

        let newInheritedType = InheritedTypeSyntax(
            type: IdentifierTypeSyntax(
                name: .identifier(protocolName, trailingTrivia: .space)
            )
        )

        // Either append to the existing clause or generate a new one
        let updatedDeclaration: DeclGroupSyntax
        if var inheritanceClause = declaration.inheritanceClause {
            // Check for existing conformance
            if inheritanceClause.inheritedTypes.contains(where: { $0.type.trimmedDescription == protocolName }) {
                // Already conforms!
                return nil
            }

            // Add a trailing comma to the last protocol
            let lastIndex = inheritanceClause.inheritedTypes.index(before: inheritanceClause.inheritedTypes.endIndex)
            var lastItem = inheritanceClause.inheritedTypes[lastIndex]
            lastItem = lastItem
                .with(\.type, lastItem.type.trimmed)
                .with(\.trailingComma, .commaToken(trailingTrivia: .space))

            // Updated the clause and declaration
            inheritanceClause.inheritedTypes[lastIndex] = lastItem
            inheritanceClause.inheritedTypes.append(newInheritedType)
            updatedDeclaration = declaration.with(\.inheritanceClause, inheritanceClause)
        } else {
            // Attach a new clause and normalize spacing
            let inheritanceClause = InheritanceClauseSyntax(
                colon: .colonToken(trailingTrivia: .space),
                inheritedTypes: InheritedTypeListSyntax([newInheritedType])
            )
            updatedDeclaration = cleanDeclaration(declaration).with(\.inheritanceClause, inheritanceClause)
        }

        // Create the Fix-It replacing only the binding
        let diagnosticMessage = Self()
        let fixIt = FixIt(
            message: MockableFix(id: Self.id, message: "Insert \(protocolName)..."),
            changes: [
                .replace(
                    oldNode: Syntax(declaration),
                    newNode: Syntax(updatedDeclaration)
                )
            ]
        )

        // Target the type name, falling back to the introducer (e.g. 'struct')
        let target = declaration.asProtocol(NamedDeclSyntax.self)?.name ?? declaration.introducer
        return Diagnostic(
            node: target,
            message: diagnosticMessage,
            fixIt: fixIt
        )
    }

    /// Helper to remove trailing trivia from the type name or generic parameters so spacing stays clean.
    private static func cleanDeclaration(_ declaration: some DeclGroupSyntax) -> DeclGroupSyntax {
        if let generic = declaration.asProtocol(WithGenericParametersSyntax.self),
            let generics = generic.genericParameterClause {
            generic
                .with(\.genericParameterClause, generics.trimmed)
                .asProtocol(DeclGroupSyntax.self)!
        } else if let named = declaration.asProtocol(NamedDeclSyntax.self) {
            named
                .with(\.name, named.name.trimmed)
                .asProtocol(DeclGroupSyntax.self)!
        } else {
            declaration
        }
    }
}
