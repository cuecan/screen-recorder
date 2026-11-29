import Darwin
import Foundation

/// A diagnostic snapshot for debugging and for bug reports. It's made on this Mac and sent nowhere.
///
/// It holds no transcript words, and the home folder is shortened to `~`. A log line or an error can still
/// name a project's folder, a file or a device, so it's for a person to read before they share it.
public struct DiagnosticsReport: Codable, Equatable, Sendable {
    public struct SystemInfo: Codable, Equatable, Sendable {
        public var macOSVersion: String
        public var hardwareModel: String?
        public var architecture: String
        public var appVersion: String?
        public var appBuild: String?
        public var betaBuiltOn: String?
        public var betaExpired: Bool?

        public init(
            macOSVersion: String,
            hardwareModel: String?,
            architecture: String,
            appVersion: String?,
            appBuild: String?,
            betaBuiltOn: String?,
            betaExpired: Bool?
        ) {
            self.macOSVersion = macOSVersion
            self.hardwareModel = hardwareModel
            self.architecture = architecture
            self.appVersion = appVersion
            self.appBuild = appBuild
            self.betaBuiltOn = betaBuiltOn
            self.betaExpired = betaExpired
        }
    }

    public struct SpeechModelsInfo: Codable, Equatable, Sendable {
        public var parakeet: Bool
        public var vocabulary: Bool
        public var wordTiming: Bool

        public var allDownloaded: Bool { parakeet && vocabulary && wordTiming }

        public init(parakeet: Bool, vocabulary: Bool, wordTiming: Bool) {
            self.parakeet = parakeet
            self.vocabulary = vocabulary
            self.wordTiming = wordTiming
        }
    }

    public struct TrackDiagnostics: Codable, Equatable, Sendable {
        public var kind: String
        public var duration: TimeInterval
        public var startOffset: TimeInterval
        public var fileExists: Bool
        public var codec: String?
        public var resolution: String?
        public var captureRate: Int?
        public var measuredFrameRate: Double?
        public var sampleRate: Double?
        public var channels: Int?
    }

    public struct SourceDiagnostics: Codable, Equatable, Sendable {
        public var id: SourceID
        public var origin: Source.Origin
        public var duration: TimeInterval
        public var lipSyncMs: Int?
        public var hasTranscript: Bool
        public var hasLevels: Bool
        public var hasCleanedAudio: Bool?
        public var hasScreenAnalysis: Bool
        public var hasScreenLog: Bool
        public var tracks: [TrackDiagnostics]
    }

    public struct ProjectDiagnostics: Codable, Equatable, Sendable {
        public var projectFormatVersion: Int?
        public var editFormatVersion: Int?
        public var hasPendingMutation: Bool
        public var format: String?
        public var sourceCount: Int?
        public var clipCount: Int?
        public var overlayCount: Int?
        public var freezeCount: Int?
        public var editRevision: Int?
        public var editDuration: TimeInterval?
        public var sources: [SourceDiagnostics]
        public var loadError: String?
    }

    public var generatedAt: Date
    public var system: SystemInfo
    public var speechModels: SpeechModelsInfo?
    public var project: ProjectDiagnostics?
    public var logFile: String
    public var recentLogs: [String]
    /// The newest crash and hang reports macOS kept for CueCan, by file name. Their contents aren't read.
    public var crashReports: [String]

    /// Where macOS keeps a person's own crash and hang reports.
    public static var crashReportsDirectory: URL {
        AppLog.defaultDirectory.deletingLastPathComponent().appending(path: "DiagnosticReports", directoryHint: .isDirectory)
    }

    /// The newest reports in `directory` whose names start with the app's or the helper's name.
    public static func crashReportNames(in directory: URL, limit: Int = 5) -> [String] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return [] }
        return files
            .filter { $0.lastPathComponent.lowercased().hasPrefix("cuecan") }
            .map { (name: $0.lastPathComponent, date: (try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast) }
            .sorted { ($0.date, $0.name) > ($1.date, $1.name) }
            .prefix(max(0, limit))
            .map(\.name)
    }

    /// Collects a report from this Mac, the log, and a project folder if one is given.
    public static func collect(
        projectURL: URL? = nil,
        speechModels: SpeechModelsInfo? = nil,
        log: AppLog = .shared,
        logLines: Int = 80,
        appBundleURL: URL? = nil,
        crashReports: URL = crashReportsDirectory,
        now: Date = .now
    ) -> DiagnosticsReport {
        let resolvedBundle = appBundleURL.flatMap(Bundle.init(url:)) ?? enclosingAppBundle()
        let info = resolvedBundle?.infoDictionary
        let builtOn = info?["CueCanBuiltOn"] as? String
        let trimmedBuiltOn = builtOn?.trimmingCharacters(in: .whitespaces)
        let effectiveBuiltOn = (trimmedBuiltOn?.isEmpty == false) ? trimmedBuiltOn : nil
        let betaExpired = effectiveBuiltOn.flatMap { BetaExpiry(builtOn: $0)?.hasEnded(at: now) }

        let system = SystemInfo(
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            hardwareModel: sysctlString("hw.model"),
            architecture: architectureName,
            appVersion: info?["CFBundleShortVersionString"] as? String,
            appBuild: info?["CFBundleVersion"] as? String,
            betaBuiltOn: effectiveBuiltOn,
            betaExpired: betaExpired
        )

        let projectInfo = projectURL.map { inspectProject(at: $0) }
        let logPath = log.activeFileURL.map { AppLog.scrub($0.path(percentEncoded: false)) }
            ?? AppLog.scrub(AppLog.defaultDirectory.appending(path: AppLog.activeFileName).path(percentEncoded: false))
        let clampedLines = min(max(logLines, 0), 300)

        return DiagnosticsReport(
            generatedAt: now,
            system: system,
            speechModels: speechModels,
            project: projectInfo,
            logFile: logPath,
            recentLogs: log.recentLines(limit: clampedLines),
            crashReports: crashReportNames(in: crashReports)
        )
    }

    /// Formats the diagnostics as a compact Markdown block ready to paste into a GitHub bug report.
    public var markdown: String {
        var lines: [String] = []
        lines.append("## CueCan Diagnostics")
        lines.append("")
        let versionPart: String
        if let appVersion = system.appVersion {
            let buildSuffix = system.appBuild.map { " (\($0))" } ?? ""
            versionPart = "\(appVersion)\(buildSuffix)"
        } else {
            versionPart = "dev build"
        }
        lines.append("- **CueCan:** \(versionPart)")
        if let builtOn = system.betaBuiltOn {
            let status = system.betaExpired == true ? "expired" : "active"
            lines.append("- **Beta build date:** \(builtOn) (\(status))")
        }
        let hw = [system.hardwareModel, system.architecture].compactMap { $0 }.joined(separator: ", ")
        lines.append("- **System:** \(system.macOSVersion)\(hw.isEmpty ? "" : " (\(hw))")")
        if let models = speechModels {
            lines.append("- **Speech models:** parakeet=\(models.parakeet ? "ok" : "missing"), vocabulary=\(models.vocabulary ? "ok" : "missing"), wordTiming=\(models.wordTiming ? "ok" : "missing")")
        }

        if let project {
            lines.append("")
            lines.append("### Project")
            if let error = project.loadError {
                lines.append("- **Load error:** \(error)")
            }
            if let pf = project.projectFormatVersion {
                lines.append("- **Formats:** project v\(pf) (current v\(Project.currentFormatVersion)), edit \(project.editFormatVersion.map { "v\($0)" } ?? "unreadable") (current v\(Edit.currentFormatVersion))")
            }
            if project.hasPendingMutation {
                lines.append("- **Pending mutation:** present (`.pending-mutation.json`)")
            }
            if let format = project.format, let clips = project.clipCount, let rev = project.editRevision, let dur = project.editDuration {
                lines.append("- **Edit:** \(format), \(clips) clip(s), \(project.overlayCount ?? 0) overlay(s), \(project.freezeCount ?? 0) freeze(s), rev \(rev), \(String(format: "%.2f", dur)) s")
            }
            for source in project.sources {
                let lipSync = source.lipSyncMs.map { ", lipSync \($0) ms" } ?? ""
                let cleaned = source.hasCleanedAudio.map { $0 ? "yes" : "no" } ?? "n/a"
                lines.append("- **\(source.id)** (\(source.origin.rawValue), \(String(format: "%.2f", source.duration)) s\(lipSync)): transcript=\(source.hasTranscript ? "yes" : "no"), levels=\(source.hasLevels ? "yes" : "no"), cleaned=\(cleaned), screenAnalysis=\(source.hasScreenAnalysis ? "yes" : "no"), screenLog=\(source.hasScreenLog ? "yes" : "no")")
                for track in source.tracks {
                    var details: [String] = [
                        "\(String(format: "%.2f", track.duration)) s",
                        "offset \(String(format: "%.3f", track.startOffset)) s",
                    ]
                    if let res = track.resolution { details.append(res) }
                    if let cap = track.captureRate, let fps = track.measuredFrameRate {
                        details.append("\(cap) fps capture / \(String(format: "%.1f", fps)) fps avg")
                    }
                    if let sr = track.sampleRate, let ch = track.channels {
                        details.append("\(Int(sr)) Hz \(ch)ch")
                    }
                    if let codec = track.codec { details.append(codec) }
                    if !track.fileExists { details.append("MISSING FILE") }
                    lines.append("  - `\(track.kind)`: \(details.joined(separator: ", "))")
                }
            }
        }

        if !crashReports.isEmpty {
            lines.append("")
            lines.append("### Crash reports (`\(AppLog.scrub(Self.crashReportsDirectory.path(percentEncoded: false)))`)")
            lines.append(contentsOf: crashReports.map { "- `\($0)`" })
        }

        lines.append("")
        lines.append("### Recent logs (`\(logFile)`)")
        if recentLogs.isEmpty {
            lines.append("_No log entries recorded yet._")
        } else {
            lines.append("```")
            lines.append(contentsOf: recentLogs)
            lines.append("```")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Inspection

    private static func inspectProject(at url: URL) -> ProjectDiagnostics {
        let fm = FileManager.default
        let pendingURL = url.appending(path: ProjectFolder.pendingMutationFileName)
        let hasPending = fm.fileExists(atPath: pendingURL.path(percentEncoded: false))

        let projectStamp = formatVersion(of: url.appending(path: ProjectFolder.projectFileName))
        let editStamp = formatVersion(of: url.appending(path: ProjectFolder.editFileName))

        do {
            // Not `init(opening:)`: that finishes a half-saved change, and a report only looks.
            let folder = ProjectFolder(unchecked: url)
            let project = try folder.loadProject()
            let edit = try folder.loadEdit()
            let sources = project.sources.map { source -> SourceDiagnostics in
                let hasLevels = source.primaryAudioTrack.map { folder.loadLevels(for: source.id, original: $0.file) != nil } ?? false
                let hasCleaned = source.primaryAudioTrack.map { track in
                    folder.cleanedAudioURL(for: source.id, settings: edit.audio.settings(for: source.id), original: track.file) != nil
                }
                let hasScreenAnalysis = (try? folder.loadScreenAnalysis(for: source.id)) != nil
                let tracks = source.tracks.map { track -> TrackDiagnostics in
                    let trackURL = track.file.url(relativeTo: folder.url)
                    let exists = fm.fileExists(atPath: trackURL.path(percentEncoded: false))
                    let resolution = track.media.video.map { "\($0.width)x\($0.height)" }
                    let codec = track.media.video?.codec ?? track.media.audio?.codec
                    return TrackDiagnostics(
                        kind: track.kind.rawValue,
                        duration: track.media.duration,
                        startOffset: track.startOffset,
                        fileExists: exists,
                        codec: codec,
                        resolution: resolution,
                        captureRate: track.media.video?.captureRate,
                        measuredFrameRate: track.media.video?.frameRate,
                        sampleRate: track.media.audio?.sampleRate,
                        channels: track.media.audio?.channels
                    )
                }
                return SourceDiagnostics(
                    id: source.id,
                    origin: source.origin,
                    duration: source.duration,
                    lipSyncMs: source.lipSync.map { Int(($0 * 1000).rounded()) },
                    hasTranscript: source.transcriptFile != nil,
                    hasLevels: hasLevels,
                    hasCleanedAudio: hasCleaned,
                    hasScreenAnalysis: hasScreenAnalysis,
                    hasScreenLog: source.screenLog != nil,
                    tracks: tracks
                )
            }
            return ProjectDiagnostics(
                projectFormatVersion: project.formatVersion,
                editFormatVersion: edit.formatVersion,
                hasPendingMutation: hasPending,
                format: project.effectiveFormat.destination.rawValue,
                sourceCount: project.sources.count,
                clipCount: edit.main.count,
                overlayCount: edit.overlays.count,
                freezeCount: edit.freezes.count,
                editRevision: edit.revision,
                editDuration: edit.duration,
                sources: sources,
                loadError: nil
            )
        } catch {
            return ProjectDiagnostics(
                projectFormatVersion: projectStamp,
                editFormatVersion: editStamp,
                hasPendingMutation: hasPending,
                format: nil,
                sourceCount: nil,
                clipCount: nil,
                overlayCount: nil,
                freezeCount: nil,
                editRevision: nil,
                editDuration: nil,
                sources: [],
                loadError: AppLog.scrub(error.localizedDescription)
            )
        }
    }

    private struct FormatStamp: Decodable { let formatVersion: Int }

    private static func formatVersion(of fileURL: URL) -> Int? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? ProjectJSON.decoder.decode(FormatStamp.self, from: data).formatVersion
    }

    /// Finds the enclosing `.app` bundle, whether running inside the app or from `Contents/Helpers/cuecan`.
    private static func enclosingAppBundle() -> Bundle? {
        if Bundle.main.bundleURL.pathExtension == "app" { return Bundle.main }
        var current = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        while let dir = current, dir.path(percentEncoded: false) != "/" {
            if dir.pathExtension == "app" { return Bundle(url: dir) }
            current = dir.deletingLastPathComponent()
        }
        return nil
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static var architectureName: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }
}
