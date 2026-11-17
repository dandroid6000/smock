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

    /// Modifiers used by protocols (others will be removed)
    private static let allowedModifiers: Set<TokenKind> = [
        .keyword(.static),
        .keyword(.mutating),
        .keyword(.nonmutating),
        .keyword(.public), // 'open' will map to this
        .keyword(.package)
    ]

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

        let protocolMembers = typeMembers.compactMap { member -> MemberBlockItemSyntax? in
            guard let requirement = makeProtocolRequirement(from: member.decl, diagnostics: &diagnostics) else {
                return nil
            }
            return MemberBlockItemSyntax(decl: requirement)
        }

        // Determine protocol access level matching the type (e.g. public protocol)
        let accessModifiers = extractAccessModifiers(from: declaration)
        let associatedTypes = synthesizeAssociatedTypes(from: declaration, diagnostics: &diagnostics)

        return .init(
            name: protocolName,
            implementation: ProtocolDeclSyntax(
                modifiers: accessModifiers,
                protocolKeyword: .keyword(.protocol),
                name: .identifier(protocolName),
                memberBlock: MemberBlockSyntax(
                    members: MemberBlockItemListSyntax(associatedTypes + protocolMembers)
                )
            ),
            diagnostics: diagnostics
        )
    }

    private static func makeProtocolRequirement(
        from decl: DeclSyntax,
        diagnostics: inout [Diagnostic]
    ) -> DeclSyntax? {
        // Skip private / fileprivate declarations
        if isPrivateOrFileprivate(decl) {
            return nil
        }

        if let funcDecl = decl.as(FunctionDeclSyntax.self) {
            return DeclSyntax(transform(funcDecl))
        }

        if let varDecl = decl.as(VariableDeclSyntax.self),
            let transformed = transform(varDecl, diagnostics: &diagnostics) {
            return DeclSyntax(transformed)
        }

        if let initDecl = decl.as(InitializerDeclSyntax.self) {
            return DeclSyntax(transform(initDecl))
        }

        if let subscriptDecl = decl.as(SubscriptDeclSyntax.self) {
            return DeclSyntax(transform(subscriptDecl, diagnostics: &diagnostics))
        }

        return nil
    }
}

// MARK: - Transforms

private extension ProtocolGenerator {
    static func transform(_ funcDecl: FunctionDeclSyntax) -> FunctionDeclSyntax {
        let cleanedModifiers = cleanModifiers(funcDecl.modifiers)

        // Strip default argument expressions (not allowed in protocol requirements)
        let cleanedParams = funcDecl.signature.parameterClause.parameters.map { param in
            param.with(\.defaultValue, nil)
        }
        // Rebuild the signature
        let cleanedClause = funcDecl.signature.parameterClause
            .with(\.parameters, FunctionParameterListSyntax(cleanedParams))
        let cleanedSignature = funcDecl.signature.with(\.parameterClause, cleanedClause)

        return funcDecl
            .with(\.modifiers, cleanedModifiers)
            .with(\.signature, cleanedSignature)
            .with(\.body, nil) // Strip implementation body
    }

    static func transform(
        _ varDecl: VariableDeclSyntax,
        diagnostics: inout [Diagnostic]
    ) -> VariableDeclSyntax? {
        let cleanedModifiers = cleanModifiers(varDecl.modifiers)

        let transformedBindings = varDecl.bindings.compactMap { binding -> PatternBindingSyntax? in
            // Protocol requirements MUST have an explicit type annotation (e.g., var x: Int { get })
            guard let typeAnnotation = binding.typeAnnotation else {
                diagnostics.append(
                    ExplicitTypeDiagnostic.diagnostic(for: binding)
                )
                return nil
            }

            let accessorBlock = buildAccessorBlock(for: varDecl, diagnostics: &diagnostics)

            return binding
                .with(\.typeAnnotation, typeAnnotation)
                .with(\.initializer, nil) // Strip initial values
                .with(\.accessorBlock, accessorBlock)
        }

        if transformedBindings.isEmpty { return nil }

        return varDecl
            .with(\.bindingSpecifier, .keyword(.var)) // always use `var`
            .with(\.modifiers, cleanedModifiers)
            .with(\.bindings, PatternBindingListSyntax(transformedBindings))
    }

    static func transform(_ initDecl: InitializerDeclSyntax) -> InitializerDeclSyntax {
        let cleanedModifiers = cleanModifiers(initDecl.modifiers)

        // Strip default argument expressions (not allowed in protocol requirements)
        let cleanedParams = initDecl.signature.parameterClause.parameters.map { param in
            param.with(\.defaultValue, nil)
        }
        // Rebuild the signature
        let cleanedClause = initDecl.signature.parameterClause.with(
            \.parameters,
             FunctionParameterListSyntax(cleanedParams)
        )
        let cleanedSignature = initDecl.signature.with(\.parameterClause, cleanedClause)

        return initDecl
            .with(\.modifiers, cleanedModifiers)
            .with(\.signature, cleanedSignature)
            .with(\.body, nil) // Strip implementation body
    }

    static func transform(
        _ subscriptDecl: SubscriptDeclSyntax,
        diagnostics: inout [Diagnostic]
    ) -> SubscriptDeclSyntax {
        let cleanedModifiers = cleanModifiers(subscriptDecl.modifiers)

        // Strip default argument expressions (not allowed in protocol requirements)
        let cleanedParams = subscriptDecl.parameterClause.parameters.map { param in
            param.with(\.defaultValue, nil)
        }
        // Rebuild the clause
        let cleanedClause = subscriptDecl.parameterClause
            .with(\.parameters, FunctionParameterListSyntax(cleanedParams))

        let accessorBlock = buildAccessorBlock(for: subscriptDecl, diagnostics: &diagnostics)

        return subscriptDecl
            .with(\.modifiers, cleanedModifiers)
            .with(\.parameterClause, cleanedClause)
            .with(\.accessorBlock, accessorBlock)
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
    ///  - `open` -> `public`
    static func cleanModifiers(_ modifiers: DeclModifierListSyntax) -> DeclModifierListSyntax {
        let filtered = modifiers.compactMap { modifier -> DeclModifierSyntax? in
            var kind = modifier.name.tokenKind

            // Protocols use public, not open
            if kind == .keyword(.open) { kind = .keyword(.public) }

            guard allowedModifiers.contains(kind) else { return nil }
            return modifier.with(\.name, TokenSyntax(kind, presence: .present))
        }

        return DeclModifierListSyntax(filtered)
    }

    static func buildAccessorBlock(
        for decl: DeclSyntaxProtocol,
        diagnostics: inout [Diagnostic]
    ) -> AccessorBlockSyntax {
        // Extract info by type
        let existingBlock: AccessorBlockSyntax?
        let isVar: Bool
        if let varDecl = decl.as(VariableDeclSyntax.self) {
            existingBlock = varDecl.bindings.last?.accessorBlock
            isVar = varDecl.bindingSpecifier.tokenKind == .keyword(.var)
        } else if let subscriptDecl = decl.as(SubscriptDeclSyntax.self) {
            existingBlock = subscriptDecl.accessorBlock
            isVar = false
        } else {
            existingBlock = nil
            isVar = false
        }

        var getModifier: DeclModifierSyntax?
        var getEffects: AccessorEffectSpecifiersSyntax?
        var setModifier: DeclModifierSyntax?
        var hasSetter: Bool

        /// Indicates whether the declaration is private(set) or fileprivate(set)
        lazy var isPrivateSet = decl.asProtocol(WithModifiersSyntax.self)?.modifiers.contains { mod in
            switch (mod.name.tokenKind, mod.detail?.detail.tokenKind) {
            case (.keyword(.private), .identifier("set")), // seen experimentally
                 (.keyword(.private), .keyword(.set)), // kept for safety
                 (.keyword(.fileprivate), .identifier("set")),
                 (.keyword(.fileprivate), .keyword(.set)): true
            default: false
            }
        } ?? false

        // Process accessor block to override
        switch existingBlock?.accessors {
        case nil:
            // No accessors, base on whether it's writable and not restricted
            hasSetter = isVar && !isPrivateSet

        case .getter:
            hasSetter = false

        case .accessors(let list):
            let isObserverOnly = list.allSatisfy {
                // No getter or setter
                switch $0.accessorSpecifier.tokenKind {
                case .keyword(.get), .keyword(.set): false
                default: true
                }
            }

            if isObserverOnly {
                // No get/set, base on whether it's writable and not restricted
                hasSetter = isVar && !isPrivateSet
            } else {
                // Assume false unless a setter exists
                hasSetter = false
                for accessor in list {
                    switch accessor.accessorSpecifier.tokenKind {
                    case .keyword(.get):
                        getModifier = accessor.modifier
                        getEffects = accessor.effectSpecifiers
                    case .keyword(.set) where !isPrivateSet: // Skip if private(set) or fileprivate(set)
                        hasSetter = true
                        setModifier = accessor.modifier
                    default:
                        break
                    }
                }
            }
        }

        return AccessorBlockSyntax(
            accessors: .accessors(
                AccessorDeclListSyntax {
                    AccessorDeclSyntax(
                        modifier: getModifier,
                        accessorSpecifier: .keyword(.get),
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
        guard let genericDecl = decl.asProtocol(WithGenericParametersSyntax.self),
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
}
