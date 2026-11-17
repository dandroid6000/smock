//
//  ExplicitTypeDiagnostic.swift
//  Smock
//
//  Created by Dan Kane on 11/16/26.
//

import SwiftSyntax
import SwiftDiagnostics

/// Indicates that a variable declaration is using an inferred type from assignment.
struct ExplicitTypeDiagnostic: MockableDiagnostic {
    let message = "Unable to generate protocol requirement for implicit property type. Please use an explicit type."
    let severity: DiagnosticSeverity = .error

    /// Produces a Diagnostic with a FixIt to add a missing type annotation to a variable binding.
    static func diagnostic(for binding: PatternBindingSyntax) -> Diagnostic {
        // Infer a basic literal type if possible, or fall back to an Xcode placeholder
        let inferredTypeName = inferType(from: binding.initializer) ?? "<#Type#>"

        // Construct the TypeAnnotationSyntax (e.g., ": String ") <-- includes original trailing trivia
        let typeAnnotation = TypeAnnotationSyntax(
            colon: .colonToken(trailingTrivia: .space),
            type: IdentifierTypeSyntax(
                name: .identifier(inferredTypeName),
                trailingTrivia: binding.pattern.trailingTrivia
            )
        )

        // Build the replacement binding
        let newBinding = binding
            .with(\.pattern, binding.pattern.trimmed)
            .with(\.typeAnnotation, typeAnnotation)

        // Create the Fix-It replacing only the binding
        let diagnosticMessage = Self()
        let fixIt = FixIt(
            message: MockableFix(id: Self.id, message: "Insert '\(typeAnnotation.trimmedDescription)'"),
            changes: [
                .replace(
                    oldNode: Syntax(binding),
                    newNode: Syntax(newBinding)
                )
            ]
        )

        // Return the diagnostic attached to the property name
        return Diagnostic(
            node: binding.pattern,
            message: diagnosticMessage,
            fixIt: fixIt
        )
    }

    /// Helper to infer literal types from the initializer, used by FixIts
    private static func inferType(from initializer: InitializerClauseSyntax?) -> String? {
        guard let expr = initializer?.value else { return nil }
        return inferType(from: expr)
    }

    /// Helper to infer literal types from an expression
    private static func inferType(from expr: ExprSyntax) -> String? {
        // Literals
        if expr.is(StringLiteralExprSyntax.self) { return "String" }
        if expr.is(IntegerLiteralExprSyntax.self) { return "Int" }
        if expr.is(FloatLiteralExprSyntax.self) { return "Double" }
        if expr.is(BooleanLiteralExprSyntax.self) { return "Bool" }

        // Prefix operators (e.g., -42 or -3.14)
        if let prefixExpr = expr.as(PrefixOperatorExprSyntax.self),
           prefixExpr.operator.text == "-" || prefixExpr.operator.text == "+" {
            return inferType(from: prefixExpr.expression)
        }

        // Explicit casts (e.g., `x as? String`, `x as! Int`, `x as Double`)
        if let asExpr = expr.as(AsExprSyntax.self) {
            let baseType = asExpr.type.trimmedDescription
            // If it's a conditional cast `as?`, wrap the result in an Optional
            if asExpr.questionOrExclamationMark?.tokenKind == .postfixQuestionMark {
                return "\(baseType)?"
            }
            return baseType
        }

        // Direct initializer calls (e.g., `User()`, `Date()`, `Array<Int>()`, `MyModule.Item()`)
        if let funcCall = expr.as(FunctionCallExprSyntax.self) {
            // Simple type call: `User()` -> starts with an uppercase letter
            if let declRef = funcCall.calledExpression.as(DeclReferenceExprSyntax.self),
               declRef.baseName.text.first?.isUppercase == true {
                return declRef.baseName.text
            }
            // Generic type call: `Set<String>()`
            if let genericExpr = funcCall.calledExpression.as(GenericSpecializationExprSyntax.self),
               let declRef = genericExpr.expression.as(DeclReferenceExprSyntax.self),
               declRef.baseName.text.first?.isUppercase == true {
                return genericExpr.trimmedDescription
            }
        }

        // Array Literals (e.g., `["a", "b"]` -> `[String]`)
        if let arrayExpr = expr.as(ArrayExprSyntax.self), !arrayExpr.elements.isEmpty {
            let elementTypes = Set(arrayExpr.elements.compactMap { inferType(from: $0.expression) })
            if elementTypes.count == 1, let singleType = elementTypes.first {
                return "[\(singleType)]"
            } else {
                // Non-homogeneous
                return "[Any]"
            }
        }

        // Dictionary Literals (e.g., `["a": 1]` -> `[String: Int]`)
        if let dictExpr = expr.as(DictionaryExprSyntax.self),
           case .elements(let elements) = dictExpr.content,
           !elements.isEmpty {
            let keyTypes = Set(elements.compactMap { inferType(from: $0.key) })
            let valueTypes = Set(elements.compactMap { inferType(from: $0.value) })
            // Fall back to [Hashable: Any] if non-homogeneous
            let keyType = keyTypes.count == 1 ? keyTypes.first! : "Hashable"
            let valueType = valueTypes.count == 1 ? valueTypes.first! : "Any"

            return "[\(keyType): \(valueType)]"
        }

        // Tuples (e.g., `(1, "a")` -> `(Int, String)`)
        if let tupleExpr = expr.as(TupleExprSyntax.self) {
            let elementTypes = tupleExpr.elements.compactMap { inferType(from: $0.expression) }
            if elementTypes.count == tupleExpr.elements.count {
                return "(\(elementTypes.joined(separator: ", ")))"
            }
        }

        return nil
    }
}
