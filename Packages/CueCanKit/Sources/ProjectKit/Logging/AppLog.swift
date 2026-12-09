// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Darwin
import Foundation
import OSLog

/// Shared local log written by both `CueCan.app` and the `cuecan` helper to `~/Library/Logs/CueCan/cuecan.log`,
/// and mirrored to Apple's unified log (`com.jelled.CueCan`).
///
/// Keeping one small rotating file lets `get_diagnostics` and `cuecan diagnose` read recent events from both
/// processes across restarts without shelling out to `log show`. Log lifecycle events, measurements and
/// failures, and never transcript text. A line can name a device or another app, or carry an error's own wording, which may
/// include a file or folder name: nothing sends the log anywhere, and a person shares it by hand.
public final class AppLog: @unchecked Sendable {
    public static let subsystem = "com.jelled.CueCan"
    public static let activeFileName = "cuecan.log"
    public static let previousFileName = "cuecan.1.log"
    static let lockFileName = ".cuecan.log.lock"
    public static let defaultMaxBytes = 1_048_576

    /// Areas of the app that emit log lines.
    public enum Category: String, CaseIterable, Sendable {
        case app
        case recording
        case snapping
        case processing
        case editor
        case export
        case models
        case updates
        case agent
    }

    /// Severity of a log entry.
    public enum Level: String, Sendable {
        case info
        case notice
        case warning
        case error
    }

    /// The standard macOS log folder: `~/Library/Logs/CueCan`.
    public static var defaultDirectory: URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library", directoryHint: .isDirectory)
        return library.appending(path: "Logs/CueCan", directoryHint: .isDirectory)
    }

    /// The shared log used by the app and helper. Under a test runner, file writes are disabled so tests never
    /// pollute the user's real log folder; instantiate ``AppLog/init(directory:maxBytes:processName:mirrorsToOSLog:)``
    /// directly in tests that inspect log files.
    public static let shared = AppLog(
        directory: isRunningTests ? nil : defaultDirectory,
        maxBytes: defaultMaxBytes,
        processName: defaultProcessTag,
        mirrorsToOSLog: !isRunningTests
    )

    public let directory: URL?
    public let maxBytes: Int
    public let processName: String
    private let mirrorsToOSLog: Bool
    private let lock = NSLock()

    public init(
        directory: URL?,
        maxBytes: Int = defaultMaxBytes,
        processName: String? = nil,
        mirrorsToOSLog: Bool = false
    ) {
        self.directory = directory
        self.maxBytes = max(1024, maxBytes)
        self.processName = processName ?? Self.defaultProcessTag
        self.mirrorsToOSLog = mirrorsToOSLog
    }

    /// Path to the active log file, or nil when file logging is disabled.
    public var activeFileURL: URL? {
        directory?.appending(path: Self.activeFileName)
    }

    /// Path to the rotated previous log file, or nil when file logging is disabled.
    public var previousFileURL: URL? {
        directory?.appending(path: Self.previousFileName)
    }

    public func info(_ category: Category, _ message: String) {
        write(level: .info, category: category, message: message)
    }

    public func notice(_ category: Category, _ message: String) {
        write(level: .notice, category: category, message: message)
    }

    public func warning(_ category: Category, _ message: String) {
        write(level: .warning, category: category, message: message)
    }

    public func error(_ category: Category, _ message: String) {
        write(level: .error, category: category, message: message)
    }

    /// Writes one single-line entry, with the home folder shortened to `~`, to the rotating file and, when
    /// enabled, mirrors it to `OSLog`.
    public func write(level: Level, category: Category, message: String, at date: Date = .now) {
        let cleaned = Self.scrub(message)
        if mirrorsToOSLog {
            let logger = Logger(subsystem: Self.subsystem, category: category.rawValue)
            switch level {
            case .info: logger.info("\(cleaned, privacy: .public)")
            case .notice: logger.notice("\(cleaned, privacy: .public)")
            case .warning: logger.warning("\(cleaned, privacy: .public)")
            case .error: logger.error("\(cleaned, privacy: .public)")
            }
        }
        guard let directory, let activeURL = activeFileURL, let previousURL = previousFileURL else { return }
        let line = "\(Self.timestamp(date)) [\(processName)] [\(category.rawValue)] [\(level.rawValue)] \(cleaned)\n"
        guard let data = line.data(using: .utf8) else { return }

        lock.withLock {
            let fm = FileManager.default
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
            // The app and the helper write this file. Without a lock they both hold, two that find it full
            // at once would each move it aside, and the second would replace the history with a few lines.
            let guardDescriptor = open(directory.appending(path: Self.lockFileName).path(percentEncoded: false), O_RDWR | O_CREAT, 0o644)
            if guardDescriptor >= 0 { flock(guardDescriptor, LOCK_EX) }
            defer {
                if guardDescriptor >= 0 {
                    flock(guardDescriptor, LOCK_UN)
                    close(guardDescriptor)
                }
            }
            let activePath = activeURL.path(percentEncoded: false)
            if let attrs = try? fm.attributesOfItem(atPath: activePath),
               let size = attrs[.size] as? NSNumber,
               size.intValue + data.count > maxBytes
            {
                let previousPath = previousURL.path(percentEncoded: false)
                try? fm.removeItem(atPath: previousPath)
                try? fm.moveItem(atPath: activePath, toPath: previousPath)
            }
            Self.append(data, toPath: activePath)
        }
    }

    /// Reads up to the last `limit` lines across the previous and active log files, newest last.
    public func recentLines(limit: Int = 100) -> [String] {
        guard limit > 0, let activeURL = activeFileURL, let previousURL = previousFileURL else { return [] }
        return lock.withLock {
            var lines: [String] = []
            if let activeText = try? String(contentsOf: activeURL, encoding: .utf8) {
                lines = activeText.split(whereSeparator: \.isNewline).map(String.init)
            }
            if lines.count < limit, let previousText = try? String(contentsOf: previousURL, encoding: .utf8) {
                let older = previousText.split(whereSeparator: \.isNewline).map(String.init)
                lines = older + lines
            }
            let tail = lines.suffix(limit)
            return tail.map { Self.scrub($0) }
        }
    }

    /// Replaces the current user's home directory path with `~` and collapses newlines to spaces.
    public static func scrub(_ text: String, homePath: String = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)) -> String {
        let normalizedHome = homePath.hasSuffix("/") ? String(homePath.dropLast()) : homePath
        var result = text
        if !normalizedHome.isEmpty {
            result = result.replacingOccurrences(of: normalizedHome, with: "~")
        }
        return result
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    private static func append(_ data: Data, toPath path: String) {
        let fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        guard fd >= 0 else { return }
        defer { close(fd) }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let n = Darwin.write(fd, base.advanced(by: written), raw.count - written)
                if n <= 0 { break }
                written += n
            }
        }
    }

    private static var defaultProcessTag: String {
        let name = ProcessInfo.processInfo.processName.lowercased()
        if name == "cuecan" {
            return Bundle.main.bundlePath.hasSuffix(".app") ? "app" : "cuecan"
        }
        return name.isEmpty ? "cuecan" : name
    }

    private static var isRunningTests: Bool {
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil || env["SWIFT_TESTING_ENABLED"] != nil { return true }
        let name = ProcessInfo.processInfo.processName.lowercased()
        return name.contains("xctest") || name.contains("swiftpm-testing-helper")
    }
}
