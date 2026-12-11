//
//  TypeSyntax+Extensions.swift
//  Smock
//
//  Created by Dan Kane on 11/9/26.
//

import SwiftSyntax

extension DeclSyntaxProtocol {
    /// True if the `static` modifier is present.
    var isStatic: Bool {
        Syntax(self).asProtocol(WithModifiersSyntax.self)?.modifiers
            .contains { $0.name.tokenKind == .keyword(.static) } == true
    }
}

extension ProtocolDeclSyntax {
    var mockName: String {
        let protocolName = name.text
        let suffix = "Protocol" // generated from a type?
        let dropProtocol = protocolName.hasSuffix(suffix) ? suffix.count : 0
        return "\(protocolName.dropLast(dropProtocol))Mock"
    }
}

extension FunctionDeclSyntax {
    /// Matches `throws` explicitly (not `rethrows`) since the compiler can't track a throwing closure parameter through
    /// the stubbing process.
    var isThrowing: Bool {
        signature.effectSpecifiers?.throwsClause?.throwsSpecifier.tokenKind == .keyword(.throws)
    }

    /// True if `asyncSpecifier` is non-nil.
    var isAsync: Bool {
        signature.effectSpecifiers?.asyncSpecifier != nil
    }

    func memberSignature(selfType: String) -> String {
        let parameters = signature.parameterClause.parameters.map { param in
            // Replace Self types
            param.with(\.type, param.type.withSelf(as: selfType))
        }
        let parameterClause = signature.parameterClause.with(\.parameters, FunctionParameterListSyntax(parameters))

        // Remove `rethrows` since the compiler can't track a throwing closure parameter through the stubbing process
        var effectSpecifiers = signature.effectSpecifiers
        if effectSpecifiers?.throwsClause?.throwsSpecifier.tokenKind == .keyword(.rethrows) {
            effectSpecifiers = effectSpecifiers?.with(\.throwsClause, nil)
        }
        return self.with(\.attributes, []) // e.g. @MainActor
            .with(\.modifiers, []) // e.g. static
            .with(\.funcKeyword, "") // i.e. func
            .with(
                \.signature,
                 signature
                    .with(\.parameterClause, parameterClause)
                    .with(\.effectSpecifiers, effectSpecifiers))
            .signatureDescription(removeLineBreaks: true)
    }
}

extension SubscriptDeclSyntax {
    var memberSignature: String {
        self.with(\.attributes, []) // e.g. @MainActor
            .with(\.modifiers, []) // e.g. static
            .with(\.accessorBlock, nil) // e.g. { get set }
            .signatureDescription(removeLineBreaks: true)
    }
}

extension TypeSyntax {
    /// Converts a TypeSyntax into a clean string suitable for generic specialization (e.g. `Foo<TheType>`)
    func cleanedDescription() -> String {
        guard let attributedType = self.as(AttributedTypeSyntax.self) else {
            // Nothing to remove
            return self.trimmedDescription
        }

        // Filter parameter-only attributes that break generic specialization
        let attributesToRemove: Set<String> = ["escaping", "autoclosure"]
        let filteredElements = attributedType.attributes.filter { element in
            switch element {
            case .attribute(let attribute): !attributesToRemove.contains(attribute.attributeName.trimmedDescription)
            // Keep compiler directives like #if intact
            default: true
            }
        }

        return attributedType
            .with(\.specifiers, []) // inout, isolated, consuming, borrowing, etc.
            .with(\.attributes, filteredElements)
            .trimmedDescription
    }

    /// Replaces `Self` with `concreteType`, including within generic clauses.
    func withSelf(as concreteType: String) -> TypeSyntax {
        TypeNameRewriter(origType: "Self", newType: concreteType)
            .rewrite(self).cast(TypeSyntax.self)
    }

    /// Replaces `name` with `Self`, including within generic clauses.
    func asSelf(if name: String) -> TypeSyntax {
        TypeNameRewriter(origType: name, newType: "Self")
            .rewrite(self).cast(TypeSyntax.self)
    }
}

private final class TypeNameRewriter: SyntaxRewriter {
    let origType: String
    let newType: String

    init(origType: String, newType: String) {
        self.origType = origType
        self.newType = newType
    }

    override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
        guard node.trimmedDescription == origType else {
            return super.visit(node)
        }

        var replacement = TypeSyntax(stringLiteral: newType)
        replacement.leadingTrivia = node.leadingTrivia
        replacement.trailingTrivia = node.trailingTrivia
        return replacement
    }
}
