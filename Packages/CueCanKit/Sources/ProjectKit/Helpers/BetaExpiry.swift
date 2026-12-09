// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// When a beta build stops starting new recordings (docs/decisions.md, 98).
///
/// A release build carries the day it was made; it records for `days` after that. What's already recorded
/// still opens, edits and exports afterwards, and every update carries a later day. A build with no day,
/// such as one run from Xcode, never ends.
public struct BetaExpiry: Equatable, Sendable {
    /// How long a build records for.
    public static let days = 30

    /// The first moment the build no longer records: midnight UTC, `days` after the day it was made.
    public let ends: Date

    /// - Parameter builtOn: the day the build was made, as `2026-11-15`, in UTC. Nil, empty or anything
    ///   else means the build has no end.
    public init?(builtOn: String?) {
        guard let builtOn = builtOn?.trimmingCharacters(in: .whitespaces), !builtOn.isEmpty,
              let made = try? Date(builtOn, strategy: .iso8601.year().month().day())
        else { return nil }
        ends = made.addingTimeInterval(TimeInterval(Self.days) * 24 * 60 * 60)
    }

    /// Whether the build has stopped recording.
    public func hasEnded(at now: Date) -> Bool { now >= ends }
}

extension BetaExpiry {
    /// The Info.plist key a release build's day is stamped under.
    public static let infoKey = "CueCanBuiltOn"

    /// The running copy's end, read from the app this process is part of: the app itself, or the app whose
    /// `Contents/Helpers` holds this command-line helper. Nil when there's no app around it or it has no day.
    public static var ofEnclosingApp: BetaExpiry? {
        BetaExpiry(builtOn: Bundle.enclosingApp?.object(forInfoDictionaryKey: infoKey) as? String)
    }
}

extension Bundle {
    /// The `.app` this process runs in, whether it's the app or a helper inside it.
    public static var enclosingApp: Bundle? {
        if Bundle.main.bundleURL.pathExtension == "app" { return Bundle.main }
        var current = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        while let dir = current, dir.path(percentEncoded: false) != "/" {
            if dir.pathExtension == "app" { return Bundle(url: dir) }
            current = dir.deletingLastPathComponent()
        }
        return nil
    }
}
