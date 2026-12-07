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

    var memberSignature: String {
        // Remove `rethrows` since the compiler can't track a throwing closure parameter through the stubbing process
        var effectSpecifiers = signature.effectSpecifiers
        if effectSpecifiers?.throwsClause?.throwsSpecifier.tokenKind == .keyword(.rethrows) {
            effectSpecifiers = effectSpecifiers?.with(\.throwsClause, nil)
        }
        return self.with(\.attributes, []) // e.g. @MainActor
            .with(\.modifiers, []) // e.g. static
            .with(\.funcKeyword, "") // i.e. func
            .with(\.signature, signature.with(\.effectSpecifiers, effectSpecifiers))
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
}
