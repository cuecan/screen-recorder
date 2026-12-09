// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// Where a media file is: inside the project folder, or anywhere else on disk.
///
/// Recorded tracks and imported overlay files live inside the project folder and are stored as relative paths,
/// so the folder can be moved safely. External source files stay where they are and are stored as absolute
/// paths.
public struct FileReference: Codable, Hashable, Sendable {
    /// A path relative to the project folder (no leading slash), or an absolute path.
    public var path: String

    public init(path: String) {
        self.path = path
    }

    /// A file inside the project folder, such as `recordings/mic.wav`.
    public static func inProject(_ relativePath: String) -> FileReference {
        FileReference(path: relativePath)
    }

    /// A file elsewhere on disk, referenced where it is.
    public static func external(_ url: URL) -> FileReference {
        FileReference(path: url.standardizedFileURL.path(percentEncoded: false))
    }

    /// Whether the file is outside the project folder.
    public var isExternal: Bool { path.hasPrefix("/") }

    /// The file's location, given the project folder it belongs to.
    public func url(relativeTo projectFolder: URL) -> URL {
        isExternal ? URL(filePath: path) : projectFolder.appending(path: path)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        path = try container.decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(path)
    }
}
