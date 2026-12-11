//
//  ProtocolGenerator.swift
//  Smock
//
//  Created by Dan Kane on 11/9/26.
//

import SwiftSyntax
import SwiftDiagnostics

/// Generates the `DeclSyntax` for a Protocol based on a non-protocol type.
struct ProtocolGenerator {
    /// The name of the protocol being generated.
    let name: String
    /// The full `ProtocolDeclSyntax` for the mock.
    let implementation: ProtocolDeclSyntax
    /// Any diagnostics generated while processing.
    let diagnostics: [Diagnostic]

    enum Error: Swift.Error, CustomStringConvertible {
        case typeNotSupported

        var description: String {
            switch self {
            case .typeNotSupported: "Mockable can only generate protocols for class, struct, actor, and enum types."
            }
        }
    }

    static func generate(from declaration: DeclSyntaxProtocol) throws -> ProtocolGenerator {

        let (typeName, typeMembers) = if let structDecl = declaration.as(StructDeclSyntax.self) {
            (structDecl.name.trimmedDescription, structDecl.memberBlock.members)
        } else if let classDecl = declaration.as(ClassDeclSyntax.self) {
            (classDecl.name.trimmedDescription, classDecl.memberBlock.members)
        } else if let actorDecl = declaration.as(ActorDeclSyntax.self) {
            (actorDecl.name.trimmedDescription, actorDecl.memberBlock.members)
        } else if let enumDecl = declaration.as(EnumDeclSyntax.self) {
            (enumDecl.name.trimmedDescription, enumDecl.memberBlock.members)
        } else {
            // Not supported
            throw Error.typeNotSupported
        }

        let protocolName = "\(typeName)Protocol"
        var diagnostics: [Diagnostic] = []

        let protocolMembers = typeMembers.flatMap { member -> [MemberBlockItemSyntax] in
            makeProtocolRequirements(from: member.decl, typeName: typeName, diagnostics: &diagnostics)
                .map { MemberBlockItemSyntax(decl: $0) }
        }

        let attributes = extractAttributes(from: declaration)
        let accessModifiers = extractAccessModifiers(from: declaration)
        let associatedTypes = synthesizeAssociatedTypes(from: declaration, diagnostics: &diagnostics)
        let inheritanceClause = synthesizeInheritanceClause(from: declaration)

        return .init(
            name: protocolName,
            implementation: ProtocolDeclSyntax(
                attributes: attributes,
                modifiers: accessModifiers,
                protocolKeyword: .keyword(.protocol),
                name: .identifier(protocolName),
                inheritanceClause: inheritanceClause,
                // Copy the where clause
                genericWhereClause: declaration
                    .asProtocol(WithGenericParametersSyntax.self)?
                    .genericWhereClause?
                    .with(\.leadingTrivia, .space),
                memberBlock: MemberBlockSyntax(
                    members: MemberBlockItemListSyntax(associatedTypes + protocolMembers)
                )
            ),
            diagnostics: diagnostics
        )
    }

    private static func makeProtocolRequirements(
        from decl: DeclSyntax,
        typeName: String,
        diagnostics: inout [Diagnostic]
    ) -> [DeclSyntax] {
        // Skip private / fileprivate declarations
        if isPrivateOrFileprivate(decl) {
            return []
        }

        if let funcDecl = decl.as(FunctionDeclSyntax.self) {
            return [DeclSyntax(transform(funcDecl, typeName: typeName))]
        }

        if let varDecl = decl.as(VariableDeclSyntax.self) {
            // Multi-binding declarations will produce multiple requirements
            return transform(varDecl, typeName: typeName, diagnostics: &diagnostics).map { DeclSyntax($0) }
        }

        if let initDecl = decl.as(InitializerDeclSyntax.self) {
            return [DeclSyntax(transform(initDecl, typeName: typeName))]
        }

        if let subscriptDecl = decl.as(SubscriptDeclSyntax.self) {
            return [DeclSyntax(transform(subscriptDecl, typeName: typeName, diagnostics: &diagnostics))]
        }

        return []
    }
}

// MARK: - Transforms

private extension ProtocolGenerator {
    static func transform(_ funcDecl: FunctionDeclSyntax, typeName: String) -> FunctionDeclSyntax {
        // Stript comments from the declaration
        let funcDecl = SignatureCleaner(removeComments: true)
            .rewrite(funcDecl)
            .as(FunctionDeclSyntax.self)!

        // Map type name to Self
        let returnClause: ReturnClauseSyntax? = if let clause = funcDecl.signature.returnClause {
            clause.with(\.type, clause.type.asSelf(if: typeName))
        } else {
            nil
        }

        let cleanedModifiers = cleanModifiers(funcDecl.modifiers)
        let cleanedParameters = cleanParameters(funcDecl.signature.parameterClause, typeName: typeName)
        let cleanedSignature = funcDecl.signature
            .with(\.parameterClause, cleanedParameters)
            .with(\.returnClause, returnClause)

        return funcDecl
            .with(\.modifiers, cleanedModifiers)
            .with(\.signature, cleanedSignature)
            .with(\.body, nil) // Strip implementation body
            .with(\.leadingTrivia, [])
            .with(\.trailingTrivia, [])
    }

    static func transform(
        _ origDecl: VariableDeclSyntax,
        typeName: String,
        diagnostics: inout [Diagnostic]
    ) -> [VariableDeclSyntax] {
        // Stript comments from the declaration
        let varDecl = SignatureCleaner(removeComments: true)
            .rewrite(origDecl)
            .as(VariableDeclSyntax.self)!

        let cleanedModifiers = cleanModifiers(varDecl.modifiers)

        // For multi-binding declarations, check later bindings if the type annotation is missing
        func getSubsequentTypeAnnotation(for index: Int) -> TypeAnnotationSyntax? {
            let childIndex = varDecl.bindings.index(at: index)
            var next = varDecl.bindings.index(after: childIndex)
            while next < varDecl.bindings.endIndex {
                if let typeAnnotation = varDecl.bindings[next].typeAnnotation {
                    return typeAnnotation
                }
                next = varDecl.bindings.index(after: next)
            }
            return nil
        }

        // Map each binding to its own declaration in the protocol
        // Note: Must iterate ORIGINAL decl here so that the binding matches for the diagnostic
        return varDecl.bindings.enumerated().compactMap { index, binding -> VariableDeclSyntax? in
            // Protocol requirements MUST have an explicit type annotation (e.g., var x: Int { get })
            guard var typeAnnotation = binding.typeAnnotation ?? getSubsequentTypeAnnotation(for: index) else {
                // Must pass the original binding to the diagnostic so it shows up inline
                let bindingIndex = origDecl.bindings.index(at: index)
                diagnostics.append(
                    ExplicitTypeDiagnostic.diagnostic(for: origDecl.bindings[bindingIndex])
                )
                return nil
            }

            // Map type name to Self
            typeAnnotation.type = typeAnnotation.type.asSelf(if: typeName)

            let accessorBlock = buildAccessorBlock(for: varDecl, diagnostics: &diagnostics)

            let updatedBinding = binding
                .with(\.typeAnnotation, typeAnnotation)
                .with(\.initializer, nil) // Strip initial values
                .with(\.accessorBlock, accessorBlock)
                .with(\.trailingComma, nil)

            return varDecl
                .with(\.bindingSpecifier, .keyword(.var)) // always use `var`
                .with(\.modifiers, cleanedModifiers)
                .with(\.bindings, PatternBindingListSyntax([updatedBinding]))
        }
    }

    static func transform(_ initDecl: InitializerDeclSyntax, typeName: String) -> InitializerDeclSyntax {
        // Stript comments from the declaration
        let initDecl = SignatureCleaner(removeComments: true)
            .rewrite(initDecl)
            .as(InitializerDeclSyntax.self)!

        let cleanedModifiers = cleanModifiers(initDecl.modifiers)
        let cleanedParameters = cleanParameters(initDecl.signature.parameterClause, typeName: typeName)
        let cleanedSignature = initDecl.signature.with(\.parameterClause, cleanedParameters)

        return initDecl
            .with(\.modifiers, cleanedModifiers)
            .with(\.signature, cleanedSignature)
            .with(\.body, nil) // Strip implementation body
            .with(\.leadingTrivia, [])
            .with(\.trailingTrivia, [])
    }

    static func transform(
        _ subscriptDecl: SubscriptDeclSyntax,
        typeName: String,
        diagnostics: inout [Diagnostic]
    ) -> SubscriptDeclSyntax {
        // Stript comments from the declaration
        let subscriptDecl = SignatureCleaner(removeComments: true)
            .rewrite(subscriptDecl)
            .as(SubscriptDeclSyntax.self)!

        // Map type name to Self
        let returnClause = subscriptDecl.returnClause
            .with(\.type, subscriptDecl.returnClause.type.asSelf(if: typeName))

        let cleanedModifiers = cleanModifiers(subscriptDecl.modifiers)
        let cleanedParameters = cleanParameters(subscriptDecl.parameterClause, typeName: typeName)
        let accessorBlock = buildAccessorBlock(for: subscriptDecl, diagnostics: &diagnostics)

        return subscriptDecl
            .with(\.modifiers, cleanedModifiers)
            .with(\.parameterClause, cleanedParameters)
            .with(\.accessorBlock, accessorBlock)
            .with(\.returnClause, returnClause)
            .with(\.leadingTrivia, [])
            .with(\.trailingTrivia, [])
    }
}

// MARK: - Conveniences

private extension ProtocolGenerator {
    /// Indicates whether the declaration has `private` or `fileprivate` modifiers.
    static func isPrivateOrFileprivate(_ decl: DeclSyntax) -> Bool {
        decl.asProtocol(WithModifiersSyntax.self)?.modifiers.contains { mod in
            // Checking detail == nil ensures private(set) is NOT skipped
            switch (mod.name.tokenKind, mod.detail) {
            case (.keyword(.private), nil),
                 (.keyword(.fileprivate), nil): true
            default: false
            }
        } == true
    }

    /// Strips modifiers that are not supported in protocols.
    ///
    /// Special cases:
    ///  - `class` -> `static`
    static func cleanModifiers(_ modifiers: DeclModifierListSyntax) -> DeclModifierListSyntax {
        let allowedModifiers: Set<TokenKind> = [
            .keyword(.static), // 'class' will map to this
            .keyword(.mutating),
            .keyword(.nonmutating),
            .keyword(.package),
            .keyword(.borrowing),
            .keyword(.consuming)
        ]

        let filtered = modifiers.compactMap { modifier -> DeclModifierSyntax? in
            var kind = modifier.name.tokenKind

            // Map to protocol modifiers if necessary
            if kind == .keyword(.open) { kind = .keyword(.public) }
            if kind == .keyword(.class) { kind = .keyword(.static) }

            guard allowedModifiers.contains(kind) else { return nil }
            return modifier.with(\.name, TokenSyntax(kind, presence: .present))
        }

        return DeclModifierListSyntax(filtered)
    }

    // Strips default argument expressions (not allowed in protocol requirements)
    static func cleanParameters(_ parameterClause: FunctionParameterClauseSyntax, typeName: String) -> FunctionParameterClauseSyntax {
        let cleanedParams = parameterClause.parameters.map { param in
            var updated = param.with(\.defaultValue, nil)

            // Convert concrete type to Self
            updated.type = param.type.asSelf(if: typeName)

            // Remove leading spaces to prevent over-indenting (formatter will fix it)
            let leadingTrivia = updated.leadingTrivia.filter { !$0.isSpaceOrTab }
            updated.leadingTrivia = Trivia(pieces: leadingTrivia)

            // Ensure no trailing space after the type if a default value existed
            updated.type.trailingTrivia = []

            // Ensure no trailing space after the comma (formatter will fix it)
            updated.trailingComma?.trailingTrivia = []

            return updated
        }

        // Remove leading spaces from right parent to prevent over-indenting (formatter will fix it)
        let rightParenTrivia = parameterClause.rightParen.leadingTrivia.filter { !$0.isSpaceOrTab }
        let rightParen = parameterClause.rightParen
            .with(\.leadingTrivia, Trivia(pieces: rightParenTrivia))

        // Rebuild the clause
        return parameterClause
            .with(\.parameters, FunctionParameterListSyntax(cleanedParams))
            .with(\.rightParen, rightParen)
    }

    static func buildAccessorBlock(
        for decl: DeclSyntaxProtocol,
        diagnostics: inout [Diagnostic]
    ) -> AccessorBlockSyntax {
        // Extract info by type
        var existingBlock: AccessorBlockSyntax?
        var declModifiers: DeclModifierListSyntax?
        var isVar = false
        if let varDecl = decl.as(VariableDeclSyntax.self) {
            existingBlock = varDecl.bindings.last?.accessorBlock
            declModifiers = varDecl.modifiers
            isVar = varDecl.bindingSpecifier.tokenKind == .keyword(.var)
        } else if let subscriptDecl = decl.as(SubscriptDeclSyntax.self) {
            existingBlock = subscriptDecl.accessorBlock
            declModifiers = subscriptDecl.modifiers
        }

        /// Indicates whether the declaration is private(set) or fileprivate(set)
        lazy var isPrivateSet = declModifiers?.contains { mod in
            switch (mod.name.tokenKind, mod.detail?.detail.tokenKind) {
            case (.keyword(.private), .identifier("set")), // seen experimentally
                 (.keyword(.private), .keyword(.set)), // kept for safety
                 (.keyword(.fileprivate), .identifier("set")),
                 (.keyword(.fileprivate), .keyword(.set)): true
            default: false
            }
        } ?? false

        var getModifier: DeclModifierSyntax?
        var getEffects: AccessorEffectSpecifiersSyntax?
        var setModifier: DeclModifierSyntax?
        var hasSetter: Bool

        // Process accessor block
        switch existingBlock?.accessors {
        case nil:
            // Stored property, base on whether it's writable and not restricted
            hasSetter = isVar && !isPrivateSet

        case .getter:
            // Computed property, no setter
            hasSetter = false

        case .accessors(let list):
            // Check for getter/setter
            if let getter = list.first(where: { $0.accessorSpecifier.tokenKind == .keyword(.get) }) {
                // Clean trivia from the modifier so it auto-indents properly
                getModifier = getter.modifier?.with(\.leadingTrivia, [])
                getEffects = getter.effectSpecifiers

                // Include setter only if not restricted
                if let setter = list.first(where: { $0.accessorSpecifier.tokenKind == .keyword(.set) }), !isPrivateSet {
                    hasSetter = true
                    setModifier = setter.modifier?.with(\.leadingTrivia, [])
                } else {
                    hasSetter = false
                }
            } else {
                // Observer only (e.g. didSet), same as stored property
                hasSetter = isVar && !isPrivateSet
            }
        }

        return AccessorBlockSyntax(
            accessors: .accessors(
                AccessorDeclListSyntax {
                    AccessorDeclSyntax(
                        modifier: getModifier,
                        accessorSpecifier: .keyword(.get, trailingTrivia: .space),
                        effectSpecifiers: getEffects
                    )
                    if hasSetter {
                        AccessorDeclSyntax(
                            modifier: setModifier,
                            accessorSpecifier: .keyword(.set)
                        )
                    }
                }
            )
        )
    }

    /// Copies @MainActor, but no other attributes
    static func extractAttributes(from decl: DeclSyntaxProtocol) -> AttributeListSyntax {
        guard let attributes = decl.asProtocol(DeclGroupSyntax.self)?.attributes else {
            return AttributeListSyntax([])
        }

        return attributes.filter { element in
            switch element {
            case let .attribute(attr): attr.attributeName.trimmedDescription == "MainActor"
            default: false
            }
        }
    }

    static func extractAccessModifiers(from decl: DeclSyntaxProtocol) -> DeclModifierListSyntax {
        guard let modifiers = decl.asProtocol(WithModifiersSyntax.self)?.modifiers else {
            return DeclModifierListSyntax([])
        }

        let publicOrPackage = modifiers.compactMap { mod in
            switch mod.name.tokenKind {
            // Map 'open' to 'public'
            case .keyword(.open): mod.with(\.name, .keyword(.public))
            // Keep 'public' and 'package'
            case .keyword(.public),
                 .keyword(.package): mod
            // Drop the rest
            default: nil
            }
        }

        return DeclModifierListSyntax(publicOrPackage)
    }

    static func synthesizeAssociatedTypes(
        from decl: some DeclSyntaxProtocol,
        diagnostics: inout [Diagnostic]
    ) -> [MemberBlockItemSyntax] {
        guard
            let genericDecl = decl.asProtocol(WithGenericParametersSyntax.self),
            let parameterClause = genericDecl.genericParameterClause
        else {
            return []
        }

        return parameterClause.parameters.compactMap { param -> MemberBlockItemSyntax? in
            // Swift protocols do not support parameter packs (`each T`) as associated types.
            guard param.specifier == nil else {
                // Emit a diagnostic to inform the user of the issue
                diagnostics.append(
                    Diagnostic(node: decl, message: ParameterPacksDiagnostic())
                )
                return nil
            }

            let inheritanceClause = param.inheritedType.map { inheritedType in
                InheritanceClauseSyntax {
                    InheritedTypeSyntax(type: inheritedType.trimmed)
                }
            }

            let assocDecl = AssociatedTypeDeclSyntax(
                associatedtypeKeyword: .keyword(.associatedtype),
                name: param.name.trimmed,
                inheritanceClause: inheritanceClause
            )

            return MemberBlockItemSyntax(decl: assocDecl)
        }
    }

    /// Keeps ~Copyable, but no other inheritance
    static func synthesizeInheritanceClause(from decl: some DeclSyntaxProtocol) -> InheritanceClauseSyntax? {
        guard let inheritanceClause = decl.asProtocol(DeclGroupSyntax.self)?.inheritanceClause else {
            return nil
        }

        guard let nonCopyable = inheritanceClause.inheritedTypes.first(where: {
            guard let suppressed = $0.type.as(SuppressedTypeSyntax.self) else { return false }
            // Handles both `~Copyable` and `~Swift.Copyable`
            let name = suppressed.type.trimmedDescription
            return name == "Copyable" || name == "Swift.Copyable"
        }) else {
            return nil
        }

        return InheritanceClauseSyntax(
            inheritedTypes: [
                nonCopyable.with(\.trailingComma, nil)
            ]
        )
    }
}
