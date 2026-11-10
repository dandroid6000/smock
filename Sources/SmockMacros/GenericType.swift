//
//  GenericType.swift
//  Smock
//
//  Created by Dan Kane on 11/9/26.
//

import SwiftSyntax

/// Represents a generic type based on an `AssociatedTypeDeclSyntax`.
struct GenericType {
    let name: String
    let inheritance: String
    var nameWithInheritance: String { "\(name)\(inheritance)" }

    init(associatedType: AssociatedTypeDeclSyntax) {
        self.name = associatedType.name.text
        self.inheritance = if let clause = associatedType.inheritanceClause {
            "\(clause.description) & Sendable"
        } else {
            ": Sendable"
        }
    }
}

extension [GenericType] {
    func clause(withInheritance: Bool = false) -> String {
        self.isEmpty ? "" : "<\(self.map { withInheritance ? $0.nameWithInheritance : $0.name }.joined(separator: ", "))>"
    }
}
