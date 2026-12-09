// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// One model CueCan runs on this Mac, as `cuecan --machine models list` reports it for Settings
/// (docs/decisions.md, 103). The app can't load models itself, so it asks the helper.
public struct LocalModel: Codable, Sendable, Equatable, Identifiable {
    public enum Runtime: String, Codable, Sendable {
        case coreML, mlx
    }

    public enum State: Codable, Sendable, Equatable {
        /// Its files are all there and can be read.
        case readable
        /// It isn't on this Mac.
        case missing
        /// Something is there, but it can't be used, for this reason.
        case unreadable(String)
    }

    /// A stable name: `parakeet-tdt-v3`, `parakeet-ctc-110m`, `nemotron-timing`, `smooth-cut`.
    public var id: String
    public var name: String
    /// What CueCan uses it for, in a few words.
    public var role: String
    public var runtime: Runtime
    /// Where it is, or where it's looked for when it's missing.
    public var path: String?
    /// Whether it's a folder the creator chose rather than CueCan's own.
    public var isCustom: Bool
    public var state: State

    public init(id: String, name: String, role: String, runtime: Runtime, path: String?, isCustom: Bool = false, state: State) {
        self.id = id
        self.name = name
        self.role = role
        self.runtime = runtime
        self.path = path
        self.isCustom = isCustom
        self.state = state
    }
}

/// Where the app keeps the folder of Smooth cut weights the creator chose, read by the helper too so the app,
/// the command line and Claude all make seams with the same model.
public enum SmoothCutModelSetting {
    /// The app's preferences domain. The helper reads the app's preference from here.
    public static let defaultsDomain = "com.jelled.CueCan"
    public static let defaultsKey = "smoothCutModelFolder"
    /// Set, it wins over the chosen folder and CueCan's own: for development and tests.
    public static let environmentKey = "CUECAN_SMOOTH_CUT_MODEL"
    /// The `cuecan-ml` executable to run instead of the one beside `cuecan`: for development and tests.
    public static let helperEnvironmentKey = "CUECAN_ML"
    /// The folder name of CueCan's own weights, in the app's `Contents/Resources/Models` or in Application
    /// Support's `CueCan/Models`.
    public static let folderName = "smooth-cut-f5"
}
