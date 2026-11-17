//
//  ParameterPacksDiagnostic.swift
//  Smock
//
//  Created by Dan Kane on 11/16/26.
//

import SwiftDiagnostics

/// Indicates that the Mockable annotation was applied to a type with a generic parameter pack.
struct ParameterPacksDiagnostic: MockableDiagnostic {
    let message: String = "Parameter packs are not supported in protocols as associated types (omitting)."
    let severity: DiagnosticSeverity = .warning
}
