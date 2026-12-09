// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// Why a tool call couldn't run as asked. Read by Claude, so each says what to send instead.
enum ToolError: Error, Equatable, LocalizedError {
    case missingArgument(String)
    case wrongType(String, expected: String)
    case invalidID(String, expected: String)
    case unknownTool(String)
    case invalidJSON(String)
    case invalidValue(String, String)
    case betaEnded

    var errorDescription: String? {
        switch self {
        case .missingArgument(let name): "“\(name)” is required."
        case .wrongType(let name, let expected): "“\(name)” should be \(expected)."
        case .invalidID(let value, let expected): "“\(value)” isn't \(expected)."
        case .unknownTool(let name): "There's no tool called “\(name)”. Run `cuecan tools` to list them."
        case .invalidJSON(let reason): "The arguments aren't valid JSON: \(reason)"
        case .invalidValue(let name, let reason): "“\(name)”: \(reason)"
        case .betaEnded: "This beta of CueCan has expired, so its tools are off. Ask the creator to update CueCan; they can still export from the app."
        }
    }
}
