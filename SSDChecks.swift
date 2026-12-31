#if CHECK
import Foundation
import zlib

enum SSDChecks {
    static func fixture(_ date: Date, _ count: UInt64, drive: String = "A",
                        boot: Date? = nil, system: String = "test", hours: UInt64? = 21,
                        cycles: UInt64 = 163, errors: UInt64 = 0, warning: UInt32 = 0) -> SSDReading {
        SSDReading(at: date, drive: drive, count: count, powerCycles: cycles,
                   mediaErrors: errors, powerOnHours: hours, warning: warning, boot: boot, system: system)
    }

    static func demo(_ date: Date) -> SSDHistory {
        let boot = date.addingTimeInterval(-80)
        var history = SSDHistory(fixture(date.addingTimeInterval(-6000), 11, hours: 20, cycles: 162))
        try! history.accept(fixture(date.addingTimeInterval(-125), 11, cycles: 162)) { _,_ in fatalError() }
        try! history.accept(fixture(date, 12, boot: boot)) { _,_ in SSDClues(restart: boot) }
        return history
    }

    static func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try Storage.create(url)
        return url
    }

    static func run() throws {
        try comparisons()
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SSDStore(folder: root)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        func t(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }
        func noEvidence(_: SSDReading, _: SSDReading) -> SSDClues { fatalError("unexpected scan") }
        let initial = store.sample(read: { fixture(base, 11) }, clues: noEvidence)
        precondition(initial.review == .baseline)
        precondition(initial.history?.changes.isEmpty == true && initial.history?.baseline.count == 11)
        let same = store.sample(read: { fixture(t(60), 11) }, clues: noEvidence)
        precondition(same.history?.latest.at == t(60))
        let offline = store.sample(read: { nil }, clues: noEvidence)
        precondition(same.review == .noSignal && offline.review == .unavailable)
        precondition(offline.fault == .unavailable && offline.history == same.history)
        let lower = store.sample(read: { fixture(t(90), 0) }, clues: noEvidence)
        precondition(lower.fault == .lower && lower.history == same.history)
        var scans = 0
        let new = SSDStore(folder: root).sample(read: { fixture(t(180), 12, boot: t(150)) }) { old, new in
            scans += 1
            return SSDClues.collect(old, new, logs: root, reports: root)
        }
        let first = new.history!.changes[0]
        precondition(new.review == .newShutdown)
        let stale = SSDChange(before: fixture(base, 2), after: fixture(t(7000), 3),
                              clues: SSDClues(restart: t(6600), shutdown: t(6500), report: t(900)))
        precondition(stale.hypothesis == .unclear)
        precondition(SSDChange(before: fixture(base, 1), after: fixture(t(10), 2, system: ""),
                               clues: SSDClues(restart: t(5), shutdown: t(4))).hypothesis == .unclear)
        let bytes = try Data(contentsOf: store.file)
        precondition(String(decoding: bytes, as: UTF8.self).contains("interrupted"))
        precondition(first.delta == 1 && first.before.at == t(60) && first.after.at == t(180))
        precondition(first.hypothesis == .interrupted && first.clues.restart == t(150) && scans == 1)
        let again = store.sample(read: { fixture(t(190), 12) }, clues: noEvidence)
        precondition(again.history?.changes == [first])
        let log = "test shutdown[4]: SHUTDOWN_TIME: 1800000010 4\ntest bootlog[0]: BOOT_TIME 1800000240 1\ntest shutdown[6]: SHUTDOWN_TIME: 1800000380 9\n"
        try Data(log.utf8).write(to: root.appendingPathComponent("system.log"))
        let archive = gzopen(root.appendingPathComponent("system.log.0.gz").path, "wb")!
        precondition(gzputs(archive, "test shutdown[3]: SHUTDOWN_TIME: 1800000210 1\n") > 0)
        precondition(gzclose(archive) == Z_OK)
        let panic = root.appendingPathComponent("panic-full-test.ips")
        try Data().write(to: panic)
        try FileManager.default.setAttributes([.modificationDate: t(250)], ofItemAtPath: panic.path)
        let gap = store.sample(read: { fixture(t(320), 14) }) {
            SSDClues.collect($0, $1, logs: root, reports: root)
        }
        let multi = gap.history!.changes[0]
        precondition(multi.delta == 2 && gap.history?.changes.count == 2 && multi.hypothesis == .crash)
        precondition(multi.clues == SSDClues(restart: t(240), shutdown: t(210), report: t(250)))
        let update = store.sample(read: { fixture(t(390), 15, boot: t(350), system: "new") }) {
            SSDClues.collect($0, $1, logs: root, reports: root)
        }
        precondition(update.history?.changes.first?.hypothesis == .update)
        let unknown = store.sample(read: { fixture(t(510), 16) }) { _,_ in SSDClues() }
        precondition(unknown.history?.changes.first?.hypothesis == .unclear)
        let rollback = store.sample(read: { fixture(t(455), 17) }, clues: noEvidence)
        precondition(rollback.history?.changes.first?.hypothesis == .clock)
        let swapped = store.sample(read: { fixture(t(660), 33, drive: "B") }, clues: noEvidence)
        precondition(swapped.review == .baseline)
        precondition(swapped.history?.changes == rollback.history?.changes && swapped.history?.baseline.count == 33)
        let reloaded = try store.load()
        precondition(reloaded == swapped.history)
        let bad = Data("bad history".utf8)
        try bad.write(to: store.file)
        let damaged = store.sample(read: { fixture(t(720), 35) }, clues: noEvidence)
        let preserved = try Data(contentsOf: store.file)
        precondition(damaged.fault == .damaged && preserved == bad)
        precondition(SSDTime.text(Date(timeIntervalSince1970: 0)) == "1970-01-01 08:00:00")
        InterfaceLanguage.shared.select(english: true)
        precondition(first.assessment.contains("Forced") && multi.assessment.contains("crash"))
        InterfaceLanguage.shared.select(english: false)
        precondition(unknown.history!.changes[0].assessment.contains("原因未明"))
        print("SSD tests passed: baseline, no double count on relaunch, gap, invalid read, rollback, change of drive, logs, panic, update, unknown, time zone, corrupt file, bilingual display")
    }

    static func comparisons() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SSDStore(folder: root)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        func t(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }
        func sample(_ reading: SSDReading) -> SSDStatus {
            store.sample(read: { reading }) { _, _ in fatalError("Usage alone must not scan logs") }
        }
        // Old JSON contains no powerOnHours key, including in nested change records.
        var old = SSDHistory(fixture(base, 10, hours: nil))
        try old.accept(fixture(t(10), 11, hours: nil)) { _,_ in SSDClues() }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let bytes = try encoder.encode(old)
        precondition(!String(decoding: bytes, as: UTF8.self).contains("powerOnHours"))
        try bytes.write(to: store.file)
        let upgraded = sample(fixture(t(20), 11))
        precondition(upgraded.history?.baseline == old.baseline && upgraded.history?.changes == old.changes)
        precondition(upgraded.history?.comparison.at == t(20) && upgraded.review == .newShutdown)
        let next = sample(fixture(t(30), 11, hours: 22, cycles: 164))
        precondition(next.history?.comparison.powerOnHours == 21 && next.history?.latest.powerOnHours == 22)
        precondition(next.history?.changes == old.changes)
        for lower in [fixture(t(31), 11, hours: 21, cycles: 164), fixture(t(31), 11, hours: 22, cycles: 163)] {
            let rejected = sample(lower)
            precondition(rejected.fault == .lower && rejected.history == next.history && rejected.review == .unavailable)
        }
        let swapped = sample(fixture(t(40), 0, drive: "B", hours: 0, cycles: 0))
        precondition(swapped.history?.comparison.powerOnHours == 0 && swapped.history?.firstWithHours == nil)
        precondition(swapped.review == .baseline)
        let cyclesOnly = sample(fixture(t(50), 0, drive: "B", hours: 0, cycles: 300))
        precondition(cyclesOnly.review == .noSignal && cyclesOnly.history?.changes == old.changes)
        precondition(cyclesOnly.review.guidance(cyclesOnly.history!).contains("唤醒"))
        let media = sample(fixture(t(51), 0, drive: "B", hours: 1, cycles: 300, errors: 1))
        let dropped = sample(fixture(t(52), 0, drive: "B", hours: 1, cycles: 300))
        precondition(media.review == .newMediaErrors && dropped.fault == .lower && dropped.history == media.history)
        func review(_ reading: SSDReading) -> SSDReview {
            var h = SSDHistory(fixture(base, 11))
            try! h.accept(reading) { _,_ in SSDClues() }
            return SSDStatus(history: h).review
        }
        precondition(review(fixture(t(-30), 11)) == .inconsistent)
        precondition(review(fixture(t(30), 11, hours: nil)) == .incomplete)
        precondition(review(fixture(t(30), 12, errors: 1)) == .newMediaErrors)
        precondition(review(fixture(t(30), 12, errors: 1, warning: 4)) == .warning)
        precondition(review(fixture(t(30), 11, warning: 2)) == .warning)
        precondition(SSDReview.warning.guidance(SSDHistory(fixture(base, 11, warning: 2))).contains("温度"))
        precondition(SSDStatus(history: SSDHistory(fixture(base, 11, errors: 1))).review == .priorMediaErrors)
        print("SSD comparisons passed: legacy history, common baseline, zero hours, cycle growth, media errors, warning priority, rollback")
    }

    @MainActor static func live() throws {
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let sensor = SSDMonitor(folder: folder)
        func waitForRead() throws -> SSDReading {
            let limit = Date().addingTimeInterval(8)
            while sensor.reading && Date() < limit {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            if let fault = sensor.status.fault { throw fault }
            guard !sensor.reading, let reading = sensor.status.history?.latest else { throw SSDFault.unavailable }
            return reading
        }
        sensor.poll()
        let first = try waitForRead()
        sensor.poll()
        precondition(!sensor.reading)
        Thread.sleep(forTimeInterval: 1.1)
        sensor.poll(force: true)
        let second = try waitForRead()
        guard let hours = second.powerOnHours else { throw SSDFault.unavailable }
        print("SSD SMART hours=\(hours) cycles=\(second.powerCycles) unsafe=\(second.count) review=\(sensor.status.review.rawValue)")
        if CommandLine.arguments.contains("--minute") {
            let start = ProcessInfo.processInfo.systemUptime
            repeat {
                RunLoop.current.run(until: Date().addingTimeInterval(5))
                sensor.poll()
            } while !sensor.reading && ProcessInfo.processInfo.systemUptime - start < 69
            let timed = try waitForRead()
            let elapsed = timed.at.timeIntervalSince(second.at)
            precondition((59...75).contains(elapsed))
            print("Automatic interval verified: \(elapsed) seconds, hours=\(timed.powerOnHours.map(String.init) ?? "n/a") cycles=\(timed.powerCycles) count=\(timed.count)")
        }
        sensor.flush()
        let saved = try SSDStore(folder: folder).load()
        guard first.at < second.at, first.drive == second.drive, saved?.latest.count == second.count,
              saved?.baseline.count == first.count, saved?.changes.count == (first.count < second.count ? 1 : 0)
        else { throw SSDFault.storage }
        print("SSD live (temporary only) count=\(first.count) → \(second.count) mediaErrors=\(second.mediaErrors) critical=\(second.warning) bootReadable=\(second.boot != nil) buildReadable=\(!second.system.isEmpty) changes=\(saved!.changes.count) Beijing=\(SSDTime.text(second.at))")
    }
}
#endif
