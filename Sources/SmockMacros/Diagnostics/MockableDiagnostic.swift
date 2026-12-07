//
//  MockableFix.swift
//  Smock
//
//  Created by Dan Kane on 11/16/26.
//

import SwiftSyntax
import SwiftDiagnostics

private let domain = "MockableMacro"

/// A diagnostic message for the Mockable macro.
protocol MockableDiagnostic: DiagnosticMessage {
    /// A unique ID for the diagnostic message.
    static var id: String { get }
}

// MARK: Defaults

extension MockableDiagnostic {
    static var id: String { "\(Self.self)" }
    var diagnosticID: MessageID { .init(domain: domain, id: Self.id) }
}

// MARK: - MockableFix

/// A fix for a diagnostic.
struct MockableFix: FixItMessage {
    /// The fix ID.
    let id: String
    let message: String
    var fixItID: MessageID { .init(domain: domain, id: "\(id)-FixIt") }
}
