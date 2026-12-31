import Foundation
import Combine
import Darwin
import zlib

struct SSDReading: Codable, Equatable {
    let at: Date
    let drive: String
    let count, powerCycles, mediaErrors: UInt64
    let powerOnHours: UInt64? // Absent in earlier snapshots. Zero hours is a valid reading.
    let warning: UInt32
    let boot: Date?
    let system: String

    static func read() -> Self? {
        let value = ssdRead()
        guard value.valid == 1 else { return nil }
        var boot = timeval(), length = MemoryLayout<timeval>.size
        let known = sysctlbyname("kern.boottime", &boot, &length, nil, 0) == 0 && boot.tv_sec > 0
        var build = [CChar](repeating: 0, count: 128)
        var size = build.count
        let version = sysctlbyname("kern.osversion", &build, &size, nil, 0) == 0 ? String(cString: build) : ""
        return Self(at: Date(), drive: String(format: "%016llx%016llx", value.identity.0, value.identity.1),
                    count: value.unsafeShutdowns, powerCycles: value.powerCycles, mediaErrors: value.mediaErrors,
                    powerOnHours: value.hasPowerOnHours == 1 ? value.powerOnHours : nil,
                    warning: value.warning, boot: known ? Date(timeIntervalSince1970: Double(boot.tv_sec)) : nil,
                    system: version)
    }
}

// Look only when the counter increases. Never store log text, filenames or report contents.
struct SSDClues: Codable, Equatable {
    var restart: Date?
    var shutdown: Date?
    var report: Date?

    static func collect(_ before: SSDReading, _ after: SSDReading,
                        logs: URL = URL(fileURLWithPath: "/var/log"),
                        reports: URL = URL(fileURLWithPath: "/Library/Logs/DiagnosticReports")) -> Self {
        guard before.at < after.at else { return Self() }
        var clues = Self()
        func inside(_ date: Date) -> Bool { date > before.at && date <= after.at }
        if let boot = after.boot, inside(boot) { clues.restart = boot }
        // Bound work even for large or damaged archives. The current log can contain several boots.
        let files = ["system.log"] + (0..<8).map { "system.log.\($0).gz" }
        for name in files {
            let path = logs.appendingPathComponent(name)
            guard let file = gzopen(path.path, "rb") else { continue }
            defer { gzclose(file) }
            var buffer = [CChar](repeating: 0, count: 2048)
            var remaining = 1 << 20
            while remaining > 0, gzgets(file, &buffer, 2048) != nil {
                remaining -= max(1, strlen(buffer))
                let line = String(cString: buffer)
                let stop = line.contains(" shutdown[") && line.contains("]: SHUTDOWN_TIME: ")
                let start = line.contains(" bootlog[") && line.contains("]: BOOT_TIME ")
                guard stop || start else { continue }
                let marker = stop ? "]: SHUTDOWN_TIME: " : "]: BOOT_TIME "
                guard let range = line.range(of: marker),
                      let raw = line[range.upperBound...].split(whereSeparator: \.isWhitespace).first,
                      let stamp = Int64(raw) else { continue }
                let date = Date(timeIntervalSince1970: Double(stamp))
                guard inside(date) else { continue }
                if stop { clues.shutdown = max(date, clues.shutdown ?? date) }
                if start { clues.restart = max(date, clues.restart ?? date) }
            }
        }
        // Report creation/modification is a clue only. It can lag the actual crash.
        for folder in [reports, reports.appendingPathComponent("Retired")] {
            let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
            guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                          options: [.skipsHiddenFiles]) else { continue }
            for url in urls {
                let name = url.lastPathComponent.lowercased()
                guard name.hasSuffix(".panic") || (name.hasPrefix("panic-full") && name.hasSuffix(".ips")),
                      let meta = try? url.resourceValues(forKeys: keys), meta.isRegularFile == true,
                      meta.isSymbolicLink != true, let date = meta.contentModificationDate, inside(date)
                else { continue }
                clues.report = max(date, clues.report ?? date)
            }
        }
        return clues
    }
}

struct SSDChange: Identifiable, Codable, Equatable {
    let id: UUID
    let before, after: SSDReading
    let clues: SSDClues
    var delta: UInt64 { after.count - before.count }
    enum Hypothesis: String, Codable { case clock, crash, update, interrupted, unclear }
    let hypothesis: Hypothesis
    var versionChanged: Bool { Self.changed(before, after) }
    private static func changed(_ a: SSDReading, _ b: SSDReading) -> Bool {
        !a.system.isEmpty && !b.system.isEmpty && a.system != b.system
    }

    init(before: SSDReading, after: SSDReading, clues: SSDClues) {
        id = UUID()
        self.before = before
        self.after = after
        self.clues = clues
        // Save the assessment alongside the evidence as it was known at detection.
        // A stale report elsewhere in a long sampling gap is weak evidence.
        if after.at <= before.at { hypothesis = .clock }
        else if let boot = clues.restart, let report = clues.report, abs(boot.timeIntervalSince(report)) <= 1800 {
            hypothesis = .crash
        } else if clues.restart != nil && Self.changed(before, after) { hypothesis = .update }
        else if clues.restart != nil && clues.shutdown == nil { hypothesis = .interrupted }
        else { hypothesis = .unclear }
    }
}

struct SSDHistory: Codable, Equatable {
    let version: Int
    var baseline, latest: SSDReading
    // Older installs already track unsafe shutdowns. Start a common comparison
    // interval for the three counters without moving the original checkpoint.
    private(set) var firstWithHours: SSDReading?
    var comparison: SSDReading { firstWithHours ?? baseline }
    var changes: [SSDChange] = []
    var previousDrive = false

    init(_ first: SSDReading) { version = 1; baseline = first; latest = first }

    var valid: Bool {
        version == 1 && !latest.drive.isEmpty && baseline.drive == latest.drive && baseline.count <= latest.count &&
        comparison.drive == latest.drive && (baseline.count...latest.count).contains(comparison.count) &&
        changes.allSatisfy { $0.before.drive == $0.after.drive && $0.before.count < $0.after.count }
    }

    mutating func accept(_ new: SSDReading, clues: (SSDReading, SSDReading) -> SSDClues) throws {
        guard new.drive == latest.drive else {
            baseline = new
            latest = new
            firstWithHours = nil
            previousDrive = true
            return
        }
        // A transient zero must never turn the next successful read into a false alarm.
        guard new.count >= latest.count, new.mediaErrors >= latest.mediaErrors,
              new.powerCycles >= latest.powerCycles else { throw SSDFault.lower }
        if let now = new.powerOnHours, let prior = latest.powerOnHours, now < prior {
            throw SSDFault.lower
        }
        if comparison.powerOnHours == nil && new.powerOnHours != nil { firstWithHours = new }
        if new.count > latest.count {
            let evidence = new.at > latest.at ? clues(latest, new) : SSDClues()
            changes.insert(SSDChange(before: latest, after: new, clues: evidence), at: 0)
        }
        latest = new
    }
}

enum SSDFault: Error,Codable { case unavailable, lower, storage, damaged }

// Cumulative use is context, not a failure threshold. Only compare the same
// drive, and never turn a saved reading into a current all-clear after a fault.
enum SSDReview: String {
    case unavailable, warning, newMediaErrors, priorMediaErrors, inconsistent
    case newShutdown, incomplete, baseline, noSignal
}

struct SSDStatus:Codable {
    var history: SSDHistory?
    var fault: SSDFault?

    var review: SSDReview {
        guard fault == nil, let history else { return .unavailable }
        let current = history.latest, base = history.baseline, start = history.comparison
        if current.warning != 0 { return .warning }
        if current.mediaErrors > base.mediaErrors { return .newMediaErrors }
        if current.mediaErrors > 0 { return .priorMediaErrors }
        guard current.mediaErrors >= base.mediaErrors, current.powerCycles >= base.powerCycles,
              current.powerCycles >= start.powerCycles,
              current.at >= start.at, current.at >= base.at else { return .inconsistent }
        if let hours = current.powerOnHours, let first = start.powerOnHours, hours < first {
            return .inconsistent
        }
        if current.count > base.count { return .newShutdown }
        if current.powerOnHours == nil { return .incomplete }
        return current.at == base.at ? .baseline : .noSignal
    }
}

struct SSDStore {
    let folder: URL
    var file: URL { folder.appendingPathComponent("ssd-shutdowns.json") }

    func load() throws -> SSDHistory? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: file)
        guard let history = try? decoder.decode(SSDHistory.self, from: data), history.valid else {
            throw SSDFault.damaged
        }
        return history
    }

    // Compare and atomically commit the event and matching checkpoint together.
    // Serialize multiple copies too. Read the device only after acquiring the lock.
    func sample(read: () -> SSDReading? = SSDReading.read,
                clues: (SSDReading, SSDReading) -> SSDClues = { SSDClues.collect($0, $1) }) -> SSDStatus {
        var prior: SSDHistory?
        do {
            try Storage.create(folder)
            let lock = open(folder.appendingPathComponent(".ssd.lock").path,
                            O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard lock >= 0 else { throw SSDFault.storage }
            defer { close(lock) }
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw SSDFault.storage }
            prior = try load()
            guard let value = read(), !value.drive.isEmpty else { throw SSDFault.unavailable }
            var history = prior ?? SSDHistory(value)
            if prior != nil { try history.accept(value, clues: clues) }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(history).write(to: file, options: .atomic)
            return SSDStatus(history: history)
        } catch {
            return SSDStatus(history: prior, fault: (error as? SSDFault) ?? .storage)
        }
    }
}

final class SSDMonitor: ObservableObject {
    @Published private(set) var status = SSDStatus()
    @Published private(set) var reading = false
    private let queue = DispatchQueue(label: "org.macpulse.monitor.ssd", qos: .utility)
    private let store: SSDStore?
    private var lastPoll: TimeInterval?
    private var pending = false
    init(folder: URL?) { store = folder.map(SSDStore.init) }

    // Called on the main thread by the existing timer. No separate background job.
    var requestPoll:(()->Void)?
    func display(_ value:SSDStatus,busy:Bool){status=value;reading=busy}
    func poll(force: Bool = false) {
        if let requestPoll {requestPoll();return}
        guard let store else { return }
        if reading { pending = pending || force; return }
        let now = ProcessInfo.processInfo.systemUptime
        if !force, let lastPoll, now - lastPoll < 59 { return }
        lastPoll = now
        reading = true
        queue.async { [weak self] in
            let result = store.sample()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.status = result
                self.reading = false
                if self.pending { self.pending = false; self.poll(force: true) }
            }
        }
    }
    func flush() { queue.sync {} }
    #if CHECK
    func showFixture(_ history: SSDHistory) { status = SSDStatus(history: history) }
    #endif
}
